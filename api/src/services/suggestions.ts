import { createHash } from 'node:crypto';
import { Prisma, type Suggestion } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../db';
import type { LinkResult, Movement } from '../domain/linking';
import {
  buildPrompt,
  localDate,
  parseAiResult,
  type BankNotification,
  type PromptContext,
} from '../domain/notifications';
import {
  buildCategorizePrompt,
  normalizePluggyTransaction,
  parseCategorizeResult,
  type OfMovement,
  type PluggyTransaction,
} from '../domain/openFinance';
import { AiError, chatJson } from '../lib/ai';
import { fromDate, toDate, type DateStr } from '../lib/dates';
import { settleData, settleDates, settleState } from '../domain/settle';
import { HttpError, id, notFound } from '../lib/http';
import { payInvoice } from './invoices';
import { linkMovement } from './linking';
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

/** Cria a sugestão (ou devolve a que já existe com o mesmo hash) e processa. */
async function createAndProcess(
  userId: string,
  hash: string,
  data: Omit<Prisma.SuggestionUncheckedCreateInput, 'userId' | 'hash' | 'status'>,
  today: DateStr,
): Promise<{ suggestion: Suggestion; created: boolean }> {
  const existing = await prisma.suggestion.findUnique({ where: { userId_hash: { userId, hash } } });
  if (existing) return { suggestion: existing, created: false };
  let s: Suggestion;
  try {
    s = await prisma.suggestion.create({ data: { ...data, userId, hash, status: 'ERROR', reason: 'Processando' } });
  } catch (e) {
    // Duas cópias chegando juntas: a outra já criou.
    if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
      return { suggestion: await prisma.suggestion.findUniqueOrThrow({ where: { userId_hash: { userId, hash } } }), created: false };
    }
    throw e;
  }
  return { suggestion: await processSuggestion(s, today), created: true };
}

/** Recebe uma notificação de banco. A mesma notificação enviada de novo não é processada outra vez. */
export async function ingestNotification(userId: string, input: NotificationInput, today: DateStr): Promise<Suggestion> {
  const r = await createAndProcess(
    userId,
    notificationHash(input),
    {
      source: 'NOTIFICATION',
      app: input.app,
      appName: input.appName ?? null,
      title: input.title ?? null,
      text: input.text,
      postedAt: new Date(input.postedAt),
    },
    today,
  );
  return r.suggestion;
}

/**
 * Recebe uma transação do Open Finance (Pluggy). A mesma transação não é processada duas vezes.
 * `created`: false quando ela já tinha chegado antes.
 */
export function ingestOpenFinance(
  userId: string,
  of: { id: string; name: string; bankName: string },
  t: PluggyTransaction,
  today: DateStr,
) {
  return createAndProcess(
    userId,
    `pluggy:${t.id}`,
    {
      source: 'OPEN_FINANCE',
      app: 'pluggy',
      appName: of.bankName,
      title: of.name,
      text: (t.descriptionRaw || t.description || '(sem descrição)').slice(0, 4000),
      postedAt: new Date(t.date),
      externalId: t.id,
      ofAccountId: of.id,
      raw: t as unknown as Prisma.InputJsonValue,
    },
    today,
  );
}

const errorReason = (e: unknown) =>
  (e instanceof AiError ? e.message : e instanceof z.ZodError ? 'Resposta da IA fora do formato' : String(e)).slice(0, 500);

const fail = (s: Suggestion, e: unknown) =>
  prisma.suggestion.update({ where: { id: s.id }, data: { status: 'ERROR', reason: errorReason(e) } });

/** Campos de vínculo zerados. */
const noMatch = { matchKind: null, matchId: null, matchReason: null, matchConfidence: null } as const;

/**
 * Processa (ou processa de novo, depois de um erro):
 * 1. entende a movimentação (notificação: IA; Open Finance: dados da Pluggy);
 * 2. a IA procura o lançamento que ela é (conta a pagar/receber, previsão, fatura, compra no cartão);
 * 3. sem vínculo, categoriza (notificação: já veio da etapa 1; Open Finance: IA);
 * 4. fica PENDENTE: o usuário sempre aprova, com ou sem vínculo.
 */
export async function processSuggestion(s: Suggestion, today: DateStr): Promise<Suggestion> {
  return s.source === 'OPEN_FINANCE' ? processOpenFinance(s, today) : processNotification(s, today);
}

async function processNotification(s: Suggestion, today: DateStr): Promise<Suggestion> {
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
    return fail(s, e);
  }

  // Estabelecimento com nome escolhido pelo usuário: usa esse nome.
  const alias = (await merchantAliases(s.userId))(parsed.merchant);
  const fields: Fields = {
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
      data: { ...fields, ...noMatch, status: 'IGNORED', reason: parsed.reason ?? 'Não é uma movimentação' },
    });
  }

  const movement: Movement = {
    source: 'NOTIFICATION',
    type: parsed.type!,
    amount: parsed.amount!,
    date: parsed.date!,
    description: fields.description ?? null,
    merchant: parsed.merchant,
    where: await placeName(s.userId, parsed.accountId, parsed.cardId),
    onCard: parsed.channel === 'CARD' || !!parsed.cardId,
    installment: parsed.installments ? `${parsed.installments}x` : null,
    raw: [s.title, s.text].filter(Boolean).join(' · '),
  };
  let link: LinkResult;
  try {
    link = await linkMovement(s.userId, movement, { suggestionId: s.id, accountId: parsed.accountId, cardId: parsed.cardId });
  } catch (e) {
    return fail(s, e);
  }
  // A categoria já veio da leitura da notificação.
  return applyLink(s, fields, link, async () => ({}));
}

/** Transação do Open Finance da sugestão, já no formato do app (ou o motivo de ignorar). */
async function ofMovementOf(s: Suggestion) {
  const of = s.ofAccountId ? await prisma.openFinanceAccount.findUnique({ where: { id: s.ofAccountId } }) : null;
  if (!of || !s.raw) return null;
  return { of, n: normalizePluggyTransaction(s.raw as unknown as PluggyTransaction, of.type === 'CREDIT' ? 'CREDIT' : 'BANK') };
}

/** IA escolhe descrição e categoria de uma transação do Open Finance sem vínculo. */
async function categorizeOf(s: Suggestion, n: OfMovement, today: DateStr) {
  const ctx = await promptContext(s.userId, today);
  const { system, user } = buildCategorizePrompt(n, s.text, ctx);
  return parseCategorizeResult(await chatJson(system, user), n.type, ctx);
}

async function processOpenFinance(s: Suggestion, today: DateStr): Promise<Suggestion> {
  const r = await ofMovementOf(s);
  if (!r) return fail(s, 'Conta do Open Finance não encontrada (foi removida?)');
  const { of, n } = r;
  if (n.ignore) {
    return prisma.suggestion.update({ where: { id: s.id }, data: { ...noMatch, status: 'IGNORED', reason: n.reason } });
  }
  const cardId = of.cardId;
  const accountId = cardId ? null : of.accountId;
  const alias = (await merchantAliases(s.userId))(n.merchant ?? n.description);
  const fields: Fields = {
    type: n.type,
    channel: n.channel,
    amount: n.amount,
    date: toDate(n.date),
    merchant: n.merchant ?? n.description,
    description: alias ?? n.description,
    accountId,
    cardId,
    categoryId: null,
    installments: n.installments,
    confidence: null,
  };
  const movement: Movement = {
    source: 'OPEN_FINANCE',
    type: n.type,
    // Parcela: compara pelo valor da parcela (é o que está lançado em cada mês).
    amount: n.installmentAmount ?? n.amount,
    date: n.date,
    description: fields.description ?? null,
    merchant: n.merchant,
    where: await placeName(s.userId, accountId, cardId),
    onCard: !!cardId,
    installment: n.installment,
    raw: s.text,
  };
  let link: LinkResult;
  try {
    link = await linkMovement(s.userId, movement, {
      suggestionId: s.id,
      accountId,
      cardId,
      installmentNumber: n.installmentNumber,
      installmentAmount: n.installmentAmount,
    });
  } catch (e) {
    return fail(s, e);
  }
  return applyLink(s, fields, link, async () => {
    const c = await categorizeOf(s, n, today);
    return {
      categoryId: c.categoryId,
      confidence: c.confidence,
      // Nome escolhido pelo usuário ganha da descrição da IA.
      ...(alias || !c.description ? {} : { description: c.description }),
    };
  });
}

async function placeName(userId: string, accountId: string | null, cardId: string | null): Promise<string | null> {
  if (cardId) return (await prisma.creditCard.findFirst({ where: { id: cardId, userId } }))?.name ?? null;
  if (accountId) return (await prisma.account.findFirst({ where: { id: accountId, userId } }))?.name ?? null;
  return null;
}

type Fields = {
  type?: 'EXPENSE' | 'INCOME' | 'TRANSFER' | null;
  channel?: string | null;
  amount?: number | null;
  date?: Date | null;
  merchant?: string | null;
  description?: string | null;
  accountId?: string | null;
  cardId?: string | null;
  categoryId?: string | null;
  installments?: number | null;
  confidence?: number | null;
  matchKind?: Suggestion['matchKind'];
  matchId?: string | null;
  matchReason?: string | null;
  matchConfidence?: number | null;
};

/**
 * Grava o resultado do vínculo. A mesma movimentação nas duas origens vira uma só (fica a do
 * Open Finance, que traz o id do banco). Sem vínculo: categoriza.
 */
async function applyLink(
  s: Suggestion,
  fields: Fields,
  link: LinkResult,
  categorize: () => Promise<Partial<Fields>>,
): Promise<Suggestion> {
  const pending = (data: Fields) =>
    prisma.suggestion.update({ where: { id: s.id }, data: { ...data, status: 'PENDING', reason: null } });

  if (link.match?.kind === 'SUGGESTION') {
    const other = await prisma.suggestion.findUnique({ where: { id: link.match.id } });
    if (other && other.status === 'PENDING') {
      if (s.source === 'NOTIFICATION') {
        // Já chegou pelo Open Finance: a notificação só completa a categoria, se faltar lá.
        if (!other.categoryId && fields.categoryId) {
          await prisma.suggestion.update({
            where: { id: other.id },
            data: { categoryId: fields.categoryId, confidence: fields.confidence ?? null },
          });
        }
        return prisma.suggestion.update({
          where: { id: s.id },
          data: { ...fields, ...noMatch, status: 'DUPLICATE', reason: 'Já chegou pelo Open Finance', transactionId: null },
        });
      }
      // Open Finance chegou depois da notificação: herda a descrição, a categoria e o vínculo dela.
      await prisma.suggestion.update({
        where: { id: other.id },
        data: { status: 'DUPLICATE', reason: 'Juntada com a transação do Open Finance', transactionId: null },
      });
      const inherited: Fields = {
        ...fields,
        description: other.description ?? fields.description,
        categoryId: other.categoryId,
        confidence: other.confidence,
      };
      if (other.matchKind && other.matchKind !== 'SUGGESTION') {
        return pending({
          ...inherited,
          matchKind: other.matchKind,
          matchId: other.matchId,
          matchReason: other.matchReason,
          matchConfidence: other.matchConfidence,
        });
      }
      return pending({ ...inherited, ...noMatch, ...(inherited.categoryId ? {} : await safe(categorize)) });
    }
  }

  if (link.match && link.match.kind !== 'SUGGESTION') {
    return pending({
      ...fields,
      matchKind: link.match.kind,
      matchId: link.match.id,
      matchReason: link.reason,
      matchConfidence: link.confidence,
    });
  }
  return pending({ ...fields, ...noMatch, ...(await safe(categorize)) });
}

/** Categorizar é extra: se a IA falhar, a sugestão fica sem categoria (dá para escolher em Editar). */
async function safe(categorize: () => Promise<Partial<Fields>>): Promise<Partial<Fields>> {
  try {
    return await categorize();
  } catch (e) {
    console.warn('Categorização falhou:', errorReason(e));
    return {};
  }
}

export async function ownedSuggestion(userId: string, id: string): Promise<Suggestion> {
  const s = await prisma.suggestion.findFirst({ where: { id, userId } });
  if (!s) throw notFound('Sugestão');
  return s;
}

/** O usuário criou o lançamento a partir da sugestão (pelo formulário). */
export async function acceptSuggestion(userId: string, id: string, transactionId: string | null) {
  const s = await ownedSuggestion(userId, id);
  if (transactionId) {
    const t = await prisma.transaction.findFirst({ where: { id: transactionId, userId } });
    if (!t) throw notFound('Lançamento');
  }
  // Criado à mão: não é mais o vínculo da IA.
  if (s.matchKind) await prisma.suggestion.update({ where: { id: s.id }, data: noMatch });
  return markAccepted(s, transactionId);
}

/**
 * Marca como aceita e guarda no lançamento o nome como veio (para vincular nomes depois) e,
 * no Open Finance, o id da transação no banco (conciliações futuras não pegam de novo).
 */
async function markAccepted(s: Suggestion, transactionId: string | null, undoData?: Prisma.InputJsonValue) {
  if (transactionId) {
    const t = await prisma.transaction.findUnique({ where: { id: transactionId } });
    if (t) {
      await prisma.transaction.update({
        where: { id: t.id },
        data: {
          externalName: t.externalName ?? (s.merchant ? s.merchant.slice(0, 200) : null),
          externalId: s.externalId ?? t.externalId,
        },
      });
    }
  }
  return prisma.suggestion.update({
    where: { id: s.id },
    data: { status: 'ACCEPTED', transactionId, reason: null, ...(undoData !== undefined ? { undoData } : {}) },
  });
}

export const confirmSchema = z
  .object({
    /** Onde lançar: conta OU cartão. Vazio: usa o da sugestão (ou o do vínculo). */
    accountId: id.nullish(),
    cardId: id.nullish(),
  })
  .refine((v) => !(v.accountId && v.cardId), { message: 'Informe uma conta OU um cartão' });

/**
 * Aprovar com um toque.
 * - Com vínculo: dá baixa no lançamento vinculado (data e valor do banco), abate a previsão
 *   ou paga a fatura.
 * - Sem vínculo: cria o lançamento com o que foi entendido (descrição, valor, data, categoria,
 *   parcelas no cartão).
 */
export async function confirmSuggestion(userId: string, sid: string, input: z.infer<typeof confirmSchema>, today: DateStr) {
  const s = await ownedSuggestion(userId, sid);
  if (s.status !== 'PENDING') throw new HttpError(400, 'Esta sugestão já foi resolvida');
  if (!s.amount || s.amount <= 0 || (s.type !== 'EXPENSE' && s.type !== 'INCOME')) {
    throw new HttpError(400, 'Faltam dados na sugestão: use Editar');
  }
  if (s.matchKind && s.matchKind !== 'SUGGESTION' && s.matchId) return approveLink(userId, s, input, today);

  const cardId = input.cardId ?? (input.accountId ? null : s.cardId);
  const accountId = cardId ? null : (input.accountId ?? s.accountId);
  if (!accountId && !cardId) throw new HttpError(400, 'Informe uma conta OU um cartão');
  const description = (s.description ?? s.merchant ?? s.title ?? 'Lançamento').slice(0, 200);
  const created = await createTransaction(
    userId,
    {
      type: s.type,
      description,
      amount: s.amount,
      date: suggestionDate(s),
      categoryId: await categoryFor(userId, s.categoryId, s.type),
      accountId,
      cardId,
      ...(cardId && s.installments && s.installments >= 2
        ? { installments: { total: s.installments, amountIs: 'total' as const } }
        : {}),
    },
    today,
  );
  return markAccepted(s, created[0]?.id ?? null);
}

const suggestionDate = (s: Suggestion): DateStr => (s.date ? fromDate(s.date) : localDate(s.postedAt.toISOString()));

/** A categoria, se existir e combinar com o tipo. */
async function categoryFor(userId: string, categoryId: string | null, type: string): Promise<string | null> {
  if (!categoryId) return null;
  const cat = await prisma.category.findFirst({ where: { id: categoryId, userId } });
  return cat?.kind === type ? cat.id : null;
}

/** Como o lançamento vinculado estava antes da aprovação (para desfazer). */
interface UndoTx {
  txId: string;
  status: 'PENDING' | 'PAID';
  date: DateStr;
  scheduledDate: DateStr | null;
  paidAt: DateStr | null;
  amount: number;
  externalId: string | null;
  externalName: string | null;
}

async function approveLink(userId: string, s: Suggestion, input: z.infer<typeof confirmSchema>, today: DateStr) {
  const date = suggestionDate(s);
  const amount = s.amount!;
  const gone = () => new HttpError(400, 'O lançamento vinculado não existe mais: use Desvincular');

  if (s.matchKind === 'TRANSACTION') {
    const t = await prisma.transaction.findFirst({ where: { id: s.matchId!, userId } });
    if (!t) throw gone();
    const undo: UndoTx = {
      txId: t.id,
      status: t.status,
      date: fromDate(t.date),
      scheduledDate: t.scheduledDate ? fromDate(t.scheduledDate) : null,
      paidAt: t.paidAt ? fromDate(t.paidAt) : null,
      amount: t.amount,
      externalId: t.externalId,
      externalName: t.externalName,
    };
    if (!t.cardId && !t.isForecast && t.status === 'PENDING') {
      // Conta a pagar/receber: baixa no dia em que o banco movimentou, pelo valor que saiu/entrou.
      await prisma.transaction.update({
        where: { id: t.id },
        data: { status: 'PAID', amount, ...settleData(settleDates(settleState(t), 'PAID', date)) },
      });
    }
    // Já pago ou compra no cartão: só confirma (guarda o id do banco).
    return markAccepted(s, t.id, undo as unknown as Prisma.InputJsonValue);
  }

  if (s.matchKind === 'FORECAST') {
    const f = await prisma.transaction.findFirst({ where: { id: s.matchId!, userId, isForecast: true } });
    if (!f) throw gone();
    if (f.forecastState !== 'OPEN') throw new HttpError(400, 'A previsão vinculada não está mais aberta: use Desvincular');
    const cardId = input.cardId ?? (input.accountId ? null : (s.cardId ?? (s.accountId ? null : f.cardId)));
    const accountId = cardId ? null : (input.accountId ?? s.accountId ?? f.accountId);
    if (!accountId && !cardId) throw new HttpError(400, 'Informe uma conta OU um cartão');
    const created = await createTransaction(
      userId,
      {
        type: s.type as 'EXPENSE' | 'INCOME',
        description: (s.description ?? f.description).slice(0, 200),
        amount,
        date,
        categoryId: await categoryFor(userId, s.categoryId ?? f.categoryId, s.type!),
        accountId,
        cardId,
        forecastId: f.id,
      },
      today,
    );
    return markAccepted(s, created[0]?.id ?? null);
  }

  if (s.matchKind === 'INVOICE') {
    const inv = await prisma.invoice.findFirst({ where: { id: s.matchId!, card: { userId } } });
    if (!inv) throw gone();
    const payment = await payInvoice(userId, inv.id, {
      accountId: input.accountId ?? s.accountId ?? undefined,
      amount,
      date,
      status: 'PAID',
    });
    return markAccepted(s, payment.id);
  }
  throw new HttpError(400, 'Vínculo desconhecido');
}

/** Tira o vínculo proposto pela IA: a sugestão vira lançamento novo (e é categorizada). */
export async function unlinkSuggestion(userId: string, id: string, today: DateStr) {
  const s = await ownedSuggestion(userId, id);
  if (s.status !== 'PENDING' || !s.matchKind) throw new HttpError(400, 'Esta sugestão não tem vínculo');
  let extra: Partial<Fields> = {};
  if (!s.categoryId && s.source === 'OPEN_FINANCE') {
    const r = await ofMovementOf(s);
    if (r && !r.n.ignore) {
      const n = r.n;
      extra = await safe(async () => {
        const c = await categorizeOf(s, n, today);
        return { categoryId: c.categoryId, confidence: c.confidence };
      });
    }
  }
  return prisma.suggestion.update({ where: { id: s.id }, data: { ...noMatch, ...extra } });
}

export async function dismissSuggestion(userId: string, id: string) {
  const s = await ownedSuggestion(userId, id);
  return prisma.suggestion.update({ where: { id: s.id }, data: { status: 'DISMISSED' } });
}

/**
 * Desfaz: aprovada volta para pendente (o vinculado volta a ser como era, ou o lançamento criado
 * é excluído); recusada, ignorada, juntada e as baixas automáticas antigas voltam para a lista.
 */
export async function undoSuggestion(userId: string, id: string) {
  const s = await ownedSuggestion(userId, id);
  if (s.status === 'ACCEPTED') {
    const undo = s.undoData as unknown as UndoTx | null;
    if (s.matchKind === 'TRANSACTION') {
      // Vinculado: o lançamento volta a ser como era antes da aprovação (nunca é excluído).
      if (undo?.txId) {
        await prisma.transaction.updateMany({
          where: { id: undo.txId, userId },
          data: {
            status: undo.status,
            amount: undo.amount,
            date: toDate(undo.date),
            scheduledDate: undo.scheduledDate ? toDate(undo.scheduledDate) : null,
            paidAt: undo.paidAt ? toDate(undo.paidAt) : null,
            externalId: undo.externalId,
            externalName: undo.externalName,
          },
        });
      }
    } else if (s.transactionId) {
      // Criado na aprovação (novo, abatendo previsão ou pagando fatura): exclui (todas as parcelas).
      const t = await prisma.transaction.findFirst({ where: { id: s.transactionId, userId } });
      if (t) await deleteTransaction(userId, t.id, t.installmentGroupId ? 'all' : 'one');
    }
    return prisma.suggestion.update({
      where: { id: s.id },
      data: { status: 'PENDING', transactionId: null, reason: null, undoData: Prisma.DbNull },
    });
  }
  if (!['AUTO_PAID', 'ALREADY_EXISTS', 'IGNORED', 'DISMISSED', 'DUPLICATE'].includes(s.status)) {
    throw new HttpError(400, 'Só dá para desfazer o que foi aprovado, ignorado, recusado ou juntado');
  }
  return prisma.$transaction(async (tx) => {
    if (s.status === 'AUTO_PAID' && s.transactionId) {
      const paid = await tx.transaction.findFirst({ where: { id: s.transactionId, userId, status: 'PAID' } });
      if (paid) {
        // Volta para pendente na data original.
        await tx.transaction.update({
          where: { id: paid.id },
          data: { status: 'PENDING', ...settleData(settleDates(settleState(paid), 'PENDING', fromDate(paid.date))) },
        });
      }
    }
    return tx.suggestion.update({
      where: { id: s.id },
      data: { status: 'PENDING', transactionId: null, reason: null },
    });
  });
}
