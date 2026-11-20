import { Router } from 'express';
import { z } from 'zod';
import { buildCashEvents, dailyBalances } from '../domain/cashflow';
import { forecastEffective } from '../domain/forecast';
import { addDays, endOfMonth, startOfMonth, today, type DateStr } from '../lib/dates';
import { dateStr, HttpError, idList, parse } from '../lib/http';
import { expireForecasts, forecastsParam, refreshLedger, setForecastState } from '../services/forecasts';
import {
  initialBalanceOf,
  ledgerView,
  loadLedger,
  type InvoiceView,
  type Ledger,
  type TxView,
} from '../services/ledger';
import { ownedTransaction } from '../services/owned';
import {
  createTransaction,
  createTxSchema,
  deleteTransaction,
  scopeSchema,
  setTransactionStatus,
  updateTransaction,
  updateTxSchema,
} from '../services/transactions';

export const transactionsRouter = Router();

const listQuery = z.object({
  from: dateStr.optional(),
  to: dateStr.optional(),
  accountIds: idList,
  cardIds: idList,
  categoryIds: idList,
  /** Lançamentos com qualquer uma destas tags. */
  tagIds: idList,
  type: z.enum(['INCOME', 'EXPENSE', 'TRANSFER']).optional(),
  status: z.enum(['PENDING', 'PAID']).optional(),
  search: z.string().max(100).optional(),
  includeCards: z
    .enum(['true', 'false'])
    .default('true')
    .transform((v) => v === 'true'),
  /**
   * Compras no cartão na lista:
   * - invoice: agrupadas em um lançamento de fatura por cartão, no vencimento (as compras ficam no detalhe da fatura);
   * - purchase: cada compra na data da compra;
   * - payment: cada compra no vencimento da fatura.
   */
  cardDate: z.enum(['invoice', 'purchase', 'payment']).default('purchase'),
  /** Considerar previsões abertas (na lista, no resumo e nos saldos previstos). */
  forecasts: forecastsParam,
});

const normalize = (s: string) =>
  s
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase();

export function makeDto(ledger: Ledger) {
  const accountById = new Map(ledger.accounts.map((a) => [a.id, a]));
  const cardById = new Map(ledger.cards.map((c) => [c.id, c]));
  const invoiceById = new Map(ledger.invoices.map((i) => [i.id, i]));
  /** Data do último pagamento (pago) de cada fatura. */
  const lastPaidAt = new Map<string, DateStr>();
  for (const t of ledger.txs) {
    if (!t.paysInvoiceId || t.status !== 'PAID') continue;
    const prev = lastPaidAt.get(t.paysInvoiceId);
    if (!prev || t.date > prev) lastPaidAt.set(t.paysInvoiceId, t.date);
  }
  const ref = (m: Map<string, { id: string; name: string }>, id: string | null) => {
    const row = id ? m.get(id) : undefined;
    return row ? { id: row.id, name: row.name } : null;
  };

  return {
    cardById,
    tx: (t: TxView) => {
      const inv = t.invoiceId ? invoiceById.get(t.invoiceId) : undefined;
      return {
        kind: 'transaction' as const,
        id: t.id,
        type: t.type,
        status: t.status,
        description: t.description,
        amount: t.amount,
        date: t.date,
        paidAt: t.paidAt,
        notes: t.notes,
        externalName: t.externalName,
        overdue: !t.isForecast && !t.cardId && t.status === 'PENDING' && t.date < ledger.today,
        affectsBalance: !t.cardId,
        category: t.category,
        tags: t.tags,
        account: ref(accountById, t.accountId),
        toAccount: ref(accountById, t.toAccountId),
        card: ref(cardById, t.cardId),
        invoice: inv ? { id: inv.id, refMonth: inv.refMonth, dueDate: inv.dueDate } : null,
        paysInvoiceId: t.paysInvoiceId,
        installment: t.installmentGroupId
          ? { groupId: t.installmentGroupId, number: t.installmentNumber, total: t.installmentTotal }
          : null,
        recurrenceId: t.recurrenceId,
        forecast: t.isForecast
          ? {
              state: t.forecastState,
              planned: t.forecastPlanned,
              abated: t.forecastAbated,
              remaining: t.forecastRemaining,
              effective: forecastEffective({ ...t, amount: t.forecastPlanned }, ledger.today),
            }
          : null,
        forecastId: t.forecastId,
        /** Lançamento ligado: a contrapartida (na origem) ou a origem (na contrapartida). */
        counterpart: t.counterpartId
          ? { id: t.counterpartId, role: 'origin' as const }
          : t.counterpartOfId
            ? { id: t.counterpartOfId, role: 'counterpart' as const }
            : null,
      };
    },
    invoice: (i: InvoiceView) => ({
      kind: 'invoice' as const,
      id: i.id,
      description: `Fatura ${i.cardName}`,
      date: i.dueDate,
      card: ref(cardById, i.cardId),
      account: ref(accountById, i.paymentAccountId),
      refMonth: i.refMonth,
      closingDate: i.closingDate,
      dueDate: i.dueDate,
      total: i.total,
      paid: i.paid,
      remaining: i.remaining,
      forecastTotal: i.forecastTotal,
      status: i.status,
      overdue: i.status === 'OVERDUE',
      lastPaidAt: lastPaidAt.get(i.id) ?? null,
    }),
  };
}

/**
 * Lançamentos agrupados por dia, com o saldo das contas no FINAL de cada dia:
 * `realized` (só pagos) e `projected` (pagos + pendentes). Filtros de categoria/tipo/status/busca
 * mudam só a lista; os saldos sempre consideram tudo das contas filtradas.
 */
transactionsRouter.get('/', async (req, res) => {
  const q = parse(listQuery, req.query);
  const t = today();
  const from = q.from ?? startOfMonth(t);
  const to = q.to ?? endOfMonth(t);
  if (from > to) throw new HttpError(400, '"from" depois de "to"');

  await refreshLedger(req.userId, t, to);
  const ledger = await loadLedger(req.userId, t);
  const view = ledgerView(ledger, q.forecasts);
  const accFilter = q.accountIds ? new Set(q.accountIds) : null;
  const cardFilter = q.cardIds ? new Set(q.cardIds) : null;
  const catFilter = q.categoryIds ? new Set(q.categoryIds) : null;
  const tagFilter = q.tagIds ? new Set(q.tagIds) : null;
  const search = q.search ? normalize(q.search) : null;
  const dto = makeDto(ledger);

  const touchesAccounts = (ids: (string | null | undefined)[]) =>
    !accFilter || ids.some((id) => id && accFilter.has(id));

  const byDay = new Map<DateStr, unknown[]>();
  const push = (date: DateStr, item: unknown) => {
    const list = byDay.get(date) ?? [];
    list.push(item);
    byDay.set(date, list);
  };
  const summary = { income: 0, expense: 0, cardExpense: 0 };
  const byPayment = q.cardDate === 'payment';
  // Agrupado: o cartão aparece só como fatura. Busca/categoria procuram compras, então voltam a listar as compras.
  const grouped = q.cardDate === 'invoice' && !catFilter && !tagFilter && !search;
  const invoiceById = new Map(ledger.invoices.map((i) => [i.id, i]));
  /** Dia em que o lançamento aparece na lista. */
  const listDate = (tx: TxView): DateStr => {
    if (byPayment && tx.cardId && tx.invoiceId) return invoiceById.get(tx.invoiceId)?.dueDate ?? tx.date;
    return tx.date;
  };

  // Separado (compra/pagamento): a fatura aparece só enquanto tem valor a pagar; depois de paga,
  // quem aparece é o lançamento de pagamento. Na visão por pagamento ela vem antes das compras.
  // Agrupado: a fatura aparece sempre no vencimento (aberta, fechada ou paga) e substitui os
  // lançamentos de pagamento na lista (os saldos continuam contando o pagamento na data real).
  const showInvoices =
    !catFilter && !tagFilter && !search && (!q.type || q.type === 'EXPENSE') && (grouped || q.status !== 'PAID');
  const pushInvoices = () => {
    if (!showInvoices) return;
    for (const inv of ledger.invoices) {
      if (inv.dueDate < from || inv.dueDate > to) continue;
      const forecastTotal = q.forecasts ? inv.forecastTotal : 0;
      if (grouped) {
        if (inv.total <= 0 && inv.paid <= 0 && forecastTotal <= 0) continue; // fatura vazia
        if (q.status === 'PAID' && inv.remaining > 0) continue;
        if (q.status === 'PENDING' && inv.remaining <= 0) continue;
      } else if (inv.remaining <= 0) continue;
      if (cardFilter && !cardFilter.has(inv.cardId)) continue;
      if (!touchesAccounts([inv.paymentAccountId])) continue;
      push(inv.dueDate, dto.invoice(inv));
      if (grouped) summary.cardExpense += inv.total + forecastTotal;
    }
  };
  if (byPayment || grouped) pushInvoices();

  // Previsões aparecem só enquanto contam (abertas, com valor a abater); somam ao resumo pelo restante.
  const openForecasts = q.forecasts
    ? ledger.forecasts.filter((f) => forecastEffective({ ...f, amount: f.forecastPlanned }, t) > 0)
    : [];
  const listed = [...ledger.txs, ...openForecasts].sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));

  for (const tx of listed) {
    // Agrupado: compras do cartão ficam dentro da fatura. Previsões no cartão continuam na lista
    // (na data delas), porque não são compras e o usuário precisa vê-las.
    const cardForecast = !!tx.cardId && tx.isForecast;
    if (grouped && ((tx.cardId && !cardForecast) || (tx.paysInvoiceId && invoiceById.has(tx.paysInvoiceId)))) continue;
    const date = listDate(tx);
    if (date < from || date > to) continue;
    if (tx.cardId && (!q.includeCards || (cardFilter && !cardFilter.has(tx.cardId)))) continue;
    if (!tx.cardId && cardFilter) continue;
    const payAcc = tx.cardId ? dto.cardById.get(tx.cardId)?.paymentAccountId : null;
    if (!touchesAccounts([tx.accountId, tx.toAccountId, payAcc])) continue;
    if (catFilter && !(tx.categoryId && catFilter.has(tx.categoryId))) continue;
    if (tagFilter && !tx.tags.some((g) => tagFilter.has(g.id))) continue;
    if (q.type && tx.type !== q.type) continue;
    if (q.status && tx.status !== q.status) continue;
    if (search && !normalize(tx.description).includes(search)) continue;

    push(date, dto.tx(tx));
    // Agrupado: a previsão no cartão já soma no resumo pela fatura ("+ previsto").
    if (grouped && cardForecast) continue;
    const amount = tx.isForecast ? tx.forecastRemaining : tx.amount;
    if (tx.cardId) {
      if (tx.type === 'EXPENSE') summary.cardExpense += amount;
      else if (tx.type === 'INCOME') summary.cardExpense -= amount;
    } else if (tx.type === 'INCOME') summary.income += amount;
    else if (tx.type === 'EXPENSE') summary.expense += amount;
  }
  if (!byPayment && !grouped) pushInvoices();

  if (t >= from && t <= to && !byDay.has(t)) byDay.set(t, []);
  const days = [...byDay.keys()].sort();
  const openingDay = addDays(from, -1);
  const events = buildCashEvents(view.txs, view.invoices, t, accFilter);
  const balances = dailyBalances(events, initialBalanceOf(ledger.accounts, accFilter), [openingDay, ...days]);

  res.json({
    from,
    to,
    today: t,
    openingBalance: balances.get(openingDay),
    closingBalance: balances.get(days.at(-1) ?? openingDay),
    summary,
    days: days.map((date) => ({ date, balance: balances.get(date), items: byDay.get(date) })),
  });
});

transactionsRouter.get('/:id', async (req, res) => {
  await ownedTransaction(req.userId, req.params.id);
  const t = today();
  const ledger = await loadLedger(req.userId, t);
  const tx = [...ledger.txs, ...ledger.forecasts].find((x) => x.id === req.params.id)!;
  res.json(makeDto(ledger).tx(tx));
});

/** Previsões abertas (para escolher qual um lançamento real abate). ?type=INCOME|EXPENSE */
transactionsRouter.get('/forecasts/open', async (req, res) => {
  const { type } = parse(z.object({ type: z.enum(['INCOME', 'EXPENSE']).optional() }), req.query);
  const t = today();
  await expireForecasts(req.userId, t);
  const ledger = await loadLedger(req.userId, t);
  const dto = makeDto(ledger);
  res.json(
    ledger.forecasts
      .filter((f) => f.forecastState === 'OPEN' && (!type || f.type === type))
      .map((f) => dto.tx(f)),
  );
});

/** Encerra (CLOSED, o "OK") ou reabre (OPEN) uma previsão. */
transactionsRouter.patch('/:id/forecast-state', async (req, res) => {
  const { state } = parse(z.object({ state: z.enum(['OPEN', 'CLOSED']) }), req.body);
  res.json(await setForecastState(req.userId, req.params.id, state, today()));
});

transactionsRouter.post('/', async (req, res) => {
  const body = parse(createTxSchema, req.body);
  const created = await createTransaction(req.userId, body, today());
  res.status(201).json({ count: created.length, transactions: created });
});

/** ?scope=one|future|all (future/all só para fixos e parcelados). */
transactionsRouter.put('/:id', async (req, res) => {
  const scope = parse(scopeSchema, req.query.scope);
  const body = parse(updateTxSchema, req.body);
  res.json(await updateTransaction(req.userId, req.params.id, body, scope, today()));
});

transactionsRouter.patch('/:id/status', async (req, res) => {
  const { status } = parse(z.object({ status: z.enum(['PENDING', 'PAID']) }), req.body);
  res.json(await setTransactionStatus(req.userId, req.params.id, status, today()));
});

transactionsRouter.delete('/:id', async (req, res) => {
  const scope = parse(scopeSchema, req.query.scope);
  const deleted = await deleteTransaction(req.userId, req.params.id, scope);
  res.json({ deleted });
});
