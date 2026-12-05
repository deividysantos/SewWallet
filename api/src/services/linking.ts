import type { Prisma } from '@prisma/client';
import { prisma } from '../db';
import { forecastRemaining } from '../domain/forecast';
import { invoiceTotals } from '../domain/invoice';
import { buildLinkPrompt, parseLinkResult, rankCandidates, type Candidate, type LinkResult, type Movement } from '../domain/linking';
import { chatJson } from '../lib/ai';
import { addDays, fromDate, toDate, type DateStr } from '../lib/dates';
import { refLabel } from './invoices';

/** Onde a movimentação aconteceu (conta ou cartão do app) e de qual sugestão ela é. */
export interface LinkTarget {
  suggestionId: string;
  accountId: string | null;
  cardId: string | null;
  /** Valor de uma parcela (cartão, Open Finance): bate com a parcela já lançada. */
  installmentNumber?: number | null;
  installmentAmount?: number | null;
}

const between = (d: DateStr, before: number, after: number) => ({
  gte: toDate(addDays(d, -before)),
  lte: toDate(addDays(d, after)),
});
const around = (amount: number, pct: number) => ({
  gte: Math.floor(amount * (1 - pct)),
  lte: Math.ceil(amount * (1 + pct)),
});

/**
 * Lançamentos que podem ser a movimentação, para a IA escolher:
 * - conta: a pagar/receber pendentes (de 45 dias antes a 15 depois, valor ±30%), já pagos iguais (±3 dias),
 *   previsões abertas e, nas saídas, faturas dos cartões pagos por esta conta;
 * - cartão: compras já lançadas (±5 dias, valor ±5%, ou a mesma parcela) e previsões no cartão;
 * - a mesma movimentação pendente na outra origem (notificação x Open Finance).
 * Fora: o que já está ligado a outra sugestão ou já veio de um extrato (externalId).
 */
export async function gatherCandidates(userId: string, m: Movement, t: LinkTarget): Promise<Candidate[]> {
  if (m.type === 'TRANSFER') return [];
  const [accounts, cards, categories, claimed] = await Promise.all([
    prisma.account.findMany({ where: { userId }, select: { id: true, name: true } }),
    prisma.creditCard.findMany({ where: { userId }, select: { id: true, name: true, paymentAccountId: true } }),
    prisma.category.findMany({ where: { userId }, select: { id: true, name: true } }),
    prisma.suggestion.findMany({
      where: {
        userId,
        id: { not: t.suggestionId },
        OR: [
          { status: { in: ['ACCEPTED', 'AUTO_PAID', 'ALREADY_EXISTS'] }, transactionId: { not: null } },
          { status: 'PENDING', matchKind: 'TRANSACTION' },
        ],
      },
      select: { transactionId: true, matchId: true },
    }),
  ]);
  const accountName = new Map(accounts.map((a) => [a.id, a.name]));
  const cardName = new Map(cards.map((c) => [c.id, c.name]));
  const categoryName = new Map(categories.map((c) => [c.id, c.name]));
  const taken = [...new Set(claimed.flatMap((c) => [c.transactionId, c.matchId]).filter((x): x is string => !!x))];

  const base: Prisma.TransactionWhereInput = {
    userId,
    type: m.type,
    externalId: null,
    counterpartOfId: null,
    ...(taken.length ? { id: { notIn: taken } } : {}),
  };
  const select = {
    id: true,
    description: true,
    amount: true,
    date: true,
    status: true,
    accountId: true,
    cardId: true,
    categoryId: true,
    installmentNumber: true,
    installmentTotal: true,
  } as const;
  type Row = Prisma.TransactionGetPayload<{ select: typeof select }>;
  const toCandidate = (r: Row, kind: 'TRANSACTION' | 'FORECAST', amount = r.amount): Candidate => ({
    kind,
    id: r.id,
    description: r.description,
    amount,
    date: fromDate(r.date),
    status: kind === 'FORECAST' ? null : r.status,
    where: r.cardId ? (cardName.get(r.cardId) ?? null) : r.accountId ? (accountName.get(r.accountId) ?? null) : null,
    category: r.categoryId ? (categoryName.get(r.categoryId) ?? null) : null,
    installment: r.installmentNumber && r.installmentTotal ? `${r.installmentNumber}/${r.installmentTotal}` : null,
  });

  const out: Candidate[] = [];
  const d = m.date;

  if (m.onCard) {
    const cardWhere = t.cardId ? { cardId: t.cardId } : { cardId: { not: null } };
    const sameInstallment: Prisma.TransactionWhereInput[] =
      t.installmentNumber && t.installmentAmount
        ? [{ installmentNumber: t.installmentNumber, amount: t.installmentAmount, date: between(d, 45, 45) }]
        : [];
    const purchases = await prisma.transaction.findMany({
      where: {
        ...base,
        ...cardWhere,
        isForecast: false,
        OR: [{ date: between(d, 5, 5), amount: around(m.amount, 0.05) }, ...sameInstallment],
      },
      select,
      take: 50,
    });
    out.push(...purchases.map((r) => toCandidate(r, 'TRANSACTION')));
  } else {
    const accountWhere = t.accountId ? { accountId: t.accountId } : {};
    const [pending, paid, invoices] = await Promise.all([
      prisma.transaction.findMany({
        // A conta a pagar pode ter sido cadastrada em outra conta: não filtra pela conta.
        // Atrasadas entram (vencidas até 45 dias antes do pagamento).
        where: { ...base, isForecast: false, cardId: null, status: 'PENDING', date: between(d, 45, 15), amount: around(m.amount, 0.3) },
        select,
        take: 50,
      }),
      prisma.transaction.findMany({
        where: { ...base, ...accountWhere, isForecast: false, cardId: null, status: 'PAID', date: between(d, 3, 3), amount: m.amount },
        select,
        take: 20,
      }),
      m.type === 'EXPENSE'
        ? prisma.invoice.findMany({
            where: {
              card: { userId, ...(t.accountId ? { paymentAccountId: t.accountId } : {}) },
              dueDate: between(d, 20, 20),
            },
            include: {
              card: { select: { name: true } },
              items: { where: { isForecast: false }, select: { type: true, amount: true } },
              payments: { select: { amount: true, status: true } },
            },
          })
        : Promise.resolve([]),
    ]);
    out.push(...pending.map((r) => toCandidate(r, 'TRANSACTION')), ...paid.map((r) => toCandidate(r, 'TRANSACTION')));
    for (const inv of invoices) {
      // Com pagamento pendente lançado, o candidato é ele (já entrou acima).
      if (inv.payments.some((p) => p.status === 'PENDING')) continue;
      const { remaining } = invoiceTotals(inv.items, inv.payments);
      if (remaining <= 0) continue;
      out.push({
        kind: 'INVOICE',
        id: inv.id,
        description: `Fatura ${inv.card.name} ${refLabel(inv.refMonth)}`,
        amount: remaining,
        date: fromDate(inv.dueDate),
        status: 'PENDING',
        where: inv.card.name,
        category: null,
        installment: null,
      });
    }
  }

  const forecasts = await prisma.transaction.findMany({
    where: {
      userId,
      type: m.type,
      isForecast: true,
      forecastState: 'OPEN',
      ...(m.onCard ? (t.cardId ? { cardId: t.cardId } : { cardId: { not: null } }) : { cardId: null }),
      date: between(d, 10, 35),
    },
    select: { ...select, abatements: { select: { amount: true } } },
    take: 30,
  });
  for (const f of forecasts) {
    const remaining = forecastRemaining(f.amount, f.abatements.reduce((s, a) => s + a.amount, 0));
    if (remaining > 0) out.push(toCandidate(f, 'FORECAST', remaining));
  }

  const others = await prisma.suggestion.findMany({
    where: {
      userId,
      id: { not: t.suggestionId },
      status: 'PENDING',
      source: { not: m.source },
      type: m.type,
      amount: around(m.amount, 0.01),
      date: between(d, 3, 3),
    },
    take: 10,
  });
  for (const s of others) {
    out.push({
      kind: 'SUGGESTION',
      id: s.id,
      description: s.description ?? s.merchant ?? s.title ?? s.text.slice(0, 80),
      amount: s.amount!,
      date: fromDate(s.date!),
      status: 'PENDING',
      where: s.cardId ? (cardName.get(s.cardId) ?? null) : s.accountId ? (accountName.get(s.accountId) ?? null) : null,
      category: s.categoryId ? (categoryName.get(s.categoryId) ?? null) : null,
      installment: null,
    });
  }

  return rankCandidates(m, out);
}

/** Pede à IA o vínculo. Sem candidatos, nem chama. */
export async function linkMovement(userId: string, m: Movement, t: LinkTarget): Promise<LinkResult> {
  const candidates = await gatherCandidates(userId, m, t);
  if (candidates.length === 0) return { match: null, confidence: null, reason: null };
  const { system, user } = buildLinkPrompt(m, candidates);
  return parseLinkResult(await chatJson(system, user), candidates);
}
