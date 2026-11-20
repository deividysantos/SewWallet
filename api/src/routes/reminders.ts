import { Router } from 'express';
import { z } from 'zod';
import { buildCashEvents } from '../domain/cashflow';
import { addDays, endOfMonth, today } from '../lib/dates';
import { parse } from '../lib/http';
import { refreshLedger } from '../services/forecasts';
import { loadLedger } from '../services/ledger';

export const remindersRouter = Router();

const reminderQuery = z.object({
  /** Quantos dias à frente (0 = só hoje). Atrasados sempre entram. */
  days: z.coerce.number().int().min(0).max(31).default(3),
});

/**
 * O que vence até `hoje + days` e ainda não foi pago: despesas pendentes em conta e faturas
 * com valor a pagar (atrasados incluídos). Também traz o saldo das contas, para o widget.
 * Usado pelo celular (lembretes e widget), sem o app aberto.
 */
remindersRouter.get('/', async (req, res) => {
  const { days } = parse(reminderQuery, req.query);
  const t = today();
  const until = addDays(t, days);
  await refreshLedger(req.userId, t, endOfMonth(until));
  const ledger = await loadLedger(req.userId, t);
  const accountById = new Map(ledger.accounts.map((a) => [a.id, a]));

  const txItems = ledger.txs
    .filter((x) => x.type === 'EXPENSE' && !x.cardId && x.status === 'PENDING' && x.date <= until)
    .map((x) => ({
      kind: 'transaction' as const,
      id: x.id,
      description: x.installmentNumber ? `${x.description} ${x.installmentNumber}/${x.installmentTotal}` : x.description,
      amount: x.amount,
      date: x.date,
      overdue: x.date < t,
      account: x.accountId ? (accountById.get(x.accountId)?.name ?? null) : null,
      category: x.category?.name ?? null,
    }));
  const invoiceItems = ledger.invoices
    .filter((i) => i.remaining > 0 && i.status !== 'PAID' && i.dueDate <= until)
    .map((i) => ({
      kind: 'invoice' as const,
      id: i.id,
      description: `Fatura ${i.cardName}`,
      amount: i.remaining,
      date: i.dueDate,
      overdue: i.dueDate < t,
      account: accountById.get(i.paymentAccountId)?.name ?? null,
      category: null,
    }));
  const items = [...txItems, ...invoiceItems].sort(
    (a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : b.amount - a.amount),
  );

  // Saldo atual e previsto no fim do mês das contas ativas (igual à aba Contas).
  const events = buildCashEvents(ledger.txs, ledger.invoices, t, null);
  const monthEnd = endOfMonth(t);
  const active = new Set(ledger.accounts.filter((a) => !a.archived).map((a) => a.id));
  let balance = 0;
  let projected = 0;
  for (const a of ledger.accounts) {
    if (!active.has(a.id)) continue;
    balance += a.initialBalance;
    projected += a.initialBalance;
  }
  for (const e of events) {
    if (!e.accountId || !active.has(e.accountId)) continue;
    if (e.paid && e.date <= t) balance += e.delta;
    if (e.date <= monthEnd) projected += e.delta;
  }

  res.json({
    today: t,
    until,
    days,
    count: items.length,
    total: items.reduce((s, i) => s + i.amount, 0),
    overdueCount: items.filter((i) => i.overdue).length,
    dueTodayCount: items.filter((i) => i.date === t).length,
    items: items.slice(0, 50),
    balance: { today: balance, monthEnd: projected },
  });
});
