import { createHash } from 'node:crypto';
import { Prisma, type Suggestion } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../db';
import {
  buildPrompt,
  localDate,
  matchNotification,
  parseAiResult,
  type BankNotification,
  type PromptContext,
} from '../domain/notifications';
import { AiError, chatJson } from '../lib/ai';
import { fromDate, toDate, type DateStr } from '../lib/dates';
import { HttpError, id, notFound } from '../lib/http';
import { merchantAliases } from './merchants';
import { createTransaction, deleteTransaction } from './transactions';

export const notificationSchema = z.object({
  /** Pacote do app que gerou a notificação (ex.: com.nu.production). */
  app: z.string().min(1).max(200),
  appName: z.string().max(200).nullish(),
  title: z.string().max(500).nullish(),
  text: z.string().min(1).max(4000),
  postedAt: z.string().datetime({ offset: true }),
  /** Chave da notificação no Android: atualizações da mesma notificação não contam duas vezes. */
  key: z.string().max(500).nullish(),
});
export type NotificationInput = z.infer<typeof notificationSchema>;

export function notificationHash(n: NotificationInput): string {
  const parts = [n.app, n.key ?? n.postedAt, n.title ?? '', n.text];
  return createHash('sha256').update(parts.join('\u0001')).digest('hex');
}

async function promptContext(userId: string, today: DateStr): Promise<PromptContext> {
  const [accounts, cards, categories, recent] = await Promise.all([
    prisma.account.findMany({ where: { userId, archived: false }, orderBy: { name: 'asc' } }),
    prisma.creditCard.findMany({
      where: { userId, archived: false },
      include: { paymentAccount: { select: { name: true } } },
      orderBy: { name: 'asc' },
    }),
    prisma.category.findMany({ where: { userId }, orderBy: { name: 'asc' } }),
    prisma.transaction.findMany({
      where: { userId, isForecast: false, categoryId: { not: null }, type: { not: 'TRANSFER' }, counterpartOfId: null },
      orderBy: { date: 'desc' },
      take: 200,
      select: { description: true, externalName: true, categoryId: true },
    }),
  ]);
  // Um exemplo por descrição, os mais recentes primeiro (até 40).
  const seen = new Set<string>();
  const history: PromptContext['history'] = [];
  for (const t of recent) {
    const key = t.description.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    history.push({ description: t.description, merchant: t.externalName, categoryId: t.categoryId! });
    if (history.length >= 40) break;
  }
  const pick = (kind: 'EXPENSE' | 'INCOME') =>
    categories.filter((c) => c.kind === kind).map((c) => ({ id: c.id, name: c.name }));
  return {
    today,
    accounts: accounts.map((a) => ({ id: a.id, name: a.name })),
    cards: cards.map((c) => ({
      id: c.id,
      name: c.name,
      lastDigits: c.lastDigits,
      paymentAccountName: c.paymentAccount.name,
    })),
    categories: { EXPENSE: pick('EXPENSE'), INCOME: pick('INCOME') },
    history,
  };
}

/**
 * Recebe uma notificação de banco: a IA interpreta; se já existe o lançamento, dá baixa (pendente)
 * ou ignora (pago); senão vira sugestão. A mesma notificação enviada de novo não é processada outra vez.
 */
export async function ingestNotification(userId: string, input: NotificationInput, today: DateStr): Promise<Suggestion> {
  const hash = notificationHash(input);
  const existing = await prisma.suggestion.findUnique({ where: { userId_hash: { userId, hash } } });
  if (existing) return existing;
  let s: Suggestion;
  try {
    s = await prisma.suggestion.create({
      data: {
        userId,
        hash,
        status: 'ERROR',
        reason: 'Processando',
        app: input.app,
        appName: input.appName ?? null,
        title: input.title ?? null,
        text: input.text,
        postedAt: new Date(input.postedAt),
      },
    });
  } catch (e) {
    // Duas cópias chegando juntas: a outra já criou.
    if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
      return prisma.suggestion.findUniqueOrThrow({ where: { userId_hash: { userId, hash } } });
    }
    throw e;
  }
  return processSuggestion(s, today);
}

/** Interpreta (IA) e compara com os lançamentos. Também usado para tentar de novo após erro. */
export async function processSuggestion(s: Suggestion, today: DateStr): Promise<Suggestion> {
  const n: BankNotification = {
    app: s.app,
    appName: s.appName,
    title: s.title,
    text: s.text,
    postedAt: s.postedAt.toISOString(),
  };
  const ctx = await promptContext(s.userId, today);
  let parsed;
  try {
    const { system, user } = buildPrompt(n, ctx);
    parsed = parseAiResult(await chatJson(system, user), ctx, localDate(n.postedAt));
  } catch (e) {
    const reason = e instanceof AiError ? e.message : e instanceof z.ZodError ? 'Resposta da IA fora do formato' : String(e);
    return prisma.suggestion.update({ where: { id: s.id }, data: { status: 'ERROR', reason: reason.slice(0, 500) } });
  }

  // Estabelecimento com nome escolhido pelo usuário: usa esse nome.
  const alias = (await merchantAliases(s.userId))(parsed.merchant);
  const fields = {
    type: parsed.type,
    channel: parsed.channel,
    amount: parsed.amount,
    date: parsed.date ? toDate(parsed.date) : null,
    merchant: parsed.merchant,
    description: alias ?? parsed.description,
    accountId: parsed.accountId,
    cardId: parsed.cardId,
    categoryId: parsed.categoryId,
    installments: parsed.installments,
    confidence: parsed.confidence,
  };
  if (!parsed.isTransaction) {
    return prisma.suggestion.update({
      where: { id: s.id },
      data: { ...fields, status: 'IGNORED', reason: parsed.reason ?? 'Não é uma movimentação' },
    });
  }

  return prisma.$transaction(async (tx) => {
    const [candidates, linkedRows] = await Promise.all([
      tx.transaction.findMany({
        where: { userId: s.userId, isForecast: false, amount: parsed.amount!, type: parsed.type! },
        select: { id: true, type: true, status: true, amount: true, date: true, accountId: true, cardId: true },
      }),
      tx.suggestion.findMany({
        where: { userId: s.userId, transactionId: { not: null }, id: { not: s.id } },
        select: { transactionId: true },
      }),
    ]);
    const linked = new Set(linkedRows.map((r) => r.transactionId!));
    const result = matchNotification(
      parsed,
      candidates.map((c) => ({ ...c, date: fromDate(c.date) })),
      linked,
    );
    if (result.action === 'pay') {
      await tx.transaction.update({
        where: { id: result.txId },
        data: { status: 'PAID', paidAt: toDate(parsed.date!) },
      });
      return tx.suggestion.update({
        where: { id: s.id },
        data: { ...fields, status: 'AUTO_PAID', reason: null, transactionId: result.txId },
      });
    }
    if (result.action === 'exists') {
      return tx.suggestion.update({
        where: { id: s.id },
        data: { ...fields, status: 'ALREADY_EXISTS', reason: null, transactionId: result.txId },
      });
    }
    return tx.suggestion.update({
      where: { id: s.id },
      data: { ...fields, status: 'PENDING', reason: result.reason ?? null },
    });
  });
}

export async function ownedSuggestion(userId: string, id: string): Promise<Suggestion> {
  const s = await prisma.suggestion.findFirst({ where: { id, userId } });
  if (!s) throw notFound('Sugestão');
  return s;
}

/** O usuário criou o lançamento a partir da sugestão. */
export async function acceptSuggestion(userId: string, id: string, transactionId: string | null) {
  const s = await ownedSuggestion(userId, id);
  if (transactionId) {
    const t = await prisma.transaction.findFirst({ where: { id: transactionId, userId } });
    if (!t) throw notFound('Lançamento');
  }
  return markAccepted(s, transactionId);
}

/** Marca como aceita e guarda no lançamento o nome como veio (para vincular nomes depois). */
async function markAccepted(s: Suggestion, transactionId: string | null) {
  if (transactionId && s.merchant) {
    await prisma.transaction.updateMany({
      where: { id: transactionId, externalName: null },
      data: { externalName: s.merchant.slice(0, 200) },
    });
  }
  return prisma.suggestion.update({ where: { id: s.id }, data: { status: 'ACCEPTED', transactionId, reason: null } });
}

export const confirmSchema = z
  .object({
    /** Onde lançar: conta OU cartão (o app mostra e manda o que vai usar). */
    accountId: id.nullish(),
    cardId: id.nullish(),
  })
  .refine((v) => !!v.accountId !== !!v.cardId, { message: 'Informe uma conta OU um cartão' });

/**
 * Aceite com um toque: cria o lançamento com o que a IA entendeu (descrição, valor, data,
 * categoria, parcelas no cartão) e marca a sugestão como aceita.
 */
export async function confirmSuggestion(userId: string, sid: string, input: z.infer<typeof confirmSchema>, today: DateStr) {
  const s = await ownedSuggestion(userId, sid);
  if (s.status !== 'PENDING') throw new HttpError(400, 'Esta sugestão já foi resolvida');
  if (!s.amount || s.amount <= 0 || (s.type !== 'EXPENSE' && s.type !== 'INCOME')) {
    throw new HttpError(400, 'Faltam dados na sugestão: use Editar');
  }
  const description = (s.description ?? s.merchant ?? s.title ?? 'Lançamento').slice(0, 200);
  const date = s.date ? fromDate(s.date) : localDate(s.postedAt.toISOString());
  let categoryId: string | null = null;
  if (s.categoryId) {
    const cat = await prisma.category.findFirst({ where: { id: s.categoryId, userId } });
    if (cat?.kind === s.type) categoryId = cat.id;
  }
  const onCard = !!input.cardId;
  const created = await createTransaction(
    userId,
    {
      type: s.type,
      description,
      amount: s.amount,
      date,
      categoryId,
      accountId: onCard ? null : input.accountId,
      cardId: onCard ? input.cardId : null,
      ...(onCard && s.installments && s.installments >= 2
        ? { installments: { total: s.installments, amountIs: 'total' as const } }
        : {}),
    },
    today,
  );
  return markAccepted(s, created[0]?.id ?? null);
}

export async function dismissSuggestion(userId: string, id: string) {
  const s = await ownedSuggestion(userId, id);
  return prisma.suggestion.update({ where: { id: s.id }, data: { status: 'DISMISSED' } });
}

/**
 * Desfaz o que foi automático: baixa dada por engano volta o lançamento para pendente; "já existia"
 * vira sugestão (era outro lançamento). Em ambos a notificação volta para a lista de sugestões.
 */
export async function undoSuggestion(userId: string, id: string) {
  const s = await ownedSuggestion(userId, id);
  if (s.status === 'ACCEPTED') {
    // Aceita por engano: exclui o lançamento criado (todas as parcelas) e volta para as sugestões.
    if (s.transactionId) {
      const t = await prisma.transaction.findFirst({ where: { id: s.transactionId, userId } });
      if (t) await deleteTransaction(userId, t.id, t.installmentGroupId ? 'all' : 'one');
    }
    return prisma.suggestion.update({
      where: { id: s.id },
      data: { status: 'PENDING', transactionId: null, reason: null },
    });
  }
  if (s.status !== 'AUTO_PAID' && s.status !== 'ALREADY_EXISTS' && s.status !== 'IGNORED' && s.status !== 'DISMISSED') {
    throw new HttpError(400, 'Só dá para desfazer o que foi feito automaticamente, ignorado ou descartado');
  }
  return prisma.$transaction(async (tx) => {
    if (s.status === 'AUTO_PAID' && s.transactionId) {
      await tx.transaction.updateMany({
        where: { id: s.transactionId, userId, status: 'PAID' },
        data: { status: 'PENDING', paidAt: null },
      });
    }
    return tx.suggestion.update({
      where: { id: s.id },
      data: { status: 'PENDING', transactionId: null, reason: null },
    });
  });
}
