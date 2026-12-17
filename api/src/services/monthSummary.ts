import { prisma } from '../db';
import { buildBudgetSummary } from '../domain/budgets';
import { buildCashEvents, dailyBalances } from '../domain/cashflow';
import { buildCategoryReport } from '../domain/categories';
import { buildCommitments } from '../domain/commitments';
import { counterpartPairIds } from '../domain/counterpart';
import {
  buildSummaryPrompt,
  parseSummary,
  SUMMARY_SYSTEM,
  type MonthSummary,
  type SummaryInput,
} from '../domain/monthSummary';
import { AiError, aiConfigured, chatJson } from '../lib/ai';
import { addMonths, endOfMonth, startOfMonth, type DateStr } from '../lib/dates';
import { HttpError } from '../lib/http';
import { categoryTxs } from './categoryTxs';
import { refreshLedger } from './forecasts';
import { initialBalanceOf, ledgerView, loadLedger } from './ledger';

/** Junta os números do mês (como no painel Início) para a IA resumir. */
export async function collectSummaryInput(userId: string, monthRef: DateStr, today: DateStr): Promise<SummaryInput> {
  const from = startOfMonth(monthRef);
  const to = endOfMonth(from);
  await refreshLedger(userId, today, endOfMonth(addMonths(from, 3)));
  const ledger = await loadLedger(userId, today);
  // Compras para outros (com contrapartida) não são gasto do usuário.
  const pairs = counterpartPairIds(ledger.txs);
  const view = ledgerView(ledger, true);
  const txs = categoryTxs(
    ledger,
    view.txs.filter((x) => !pairs.has(x.id)),
  );
  const categories = new Map(
    (await prisma.category.findMany({ where: { userId } })).map((c) => [c.id, c]),
  );
  const report = (kind: 'INCOME' | 'EXPENSE', basis: 'projected' | 'realized') =>
    buildCategoryReport({ txs, categories, from, to, opts: { kind, cardDate: 'purchase', basis, today } });
  const expense = report('EXPENSE', 'projected');
  const income = report('INCOME', 'projected');

  const events = buildCashEvents(view.txs, view.invoices, today, null);
  const balances = dailyBalances(events, initialBalanceOf(ledger.accounts, null), [to]);

  const budgetRows = await prisma.budget.findMany({ where: { userId } });
  const budgets = buildBudgetSummary({ txs, budgets: budgetRows, categories, month: from, today });
  const commitments = buildCommitments({ txs: ledger.txs, invoices: ledger.invoices, today, months: 4 });
  // Compromissos do mês resumido em diante (no mês atual, a partir de hoje).
  const monthsAhead = commitments.months.filter((m) => m.month >= from).slice(0, 3);

  return {
    month: from,
    today,
    inProgress: today <= to,
    income: {
      projected: income.total,
      realized: report('INCOME', 'realized').total,
      previousMonth: income.previousTotal,
    },
    expense: {
      projected: expense.total,
      realized: report('EXPENSE', 'realized').total,
      previousMonth: expense.previousTotal,
      averageLast3: expense.averageTotal,
    },
    balanceMonthEnd: balances.get(to)?.projected ?? 0,
    topExpenses: expense.categories
      .filter((c) => c.total > 0)
      .slice(0, 6)
      .map((c) => ({ name: c.name, total: c.total, previous: c.previous, average: c.average })),
    budgets: budgets.items.map((b) => ({ name: b.name, budget: b.budget, spent: b.spent, status: b.status })),
    unbudgeted: budgets.unbudgeted.slice(0, 5).map((u) => ({ name: u.name, total: u.total })),
    commitments: monthsAhead.map((m) => ({ month: m.month, installments: m.installments, fixed: m.fixed })),
    invoicesDue: ledger.invoices
      .filter((i) => i.dueDate >= from && i.dueDate <= to && i.total > 0)
      .map((i) => ({ cardName: i.cardName, total: i.total, dueDate: i.dueDate, status: i.status })),
  };
}

/** Resumo do mês escrito pela IA. */
export async function monthSummary(userId: string, monthRef: DateStr, today: DateStr) {
  if (!aiConfigured()) throw new HttpError(400, 'IA não configurada no servidor (AI_API_KEY)');
  const input = await collectSummaryInput(userId, monthRef, today);
  let summary: MonthSummary | null;
  try {
    summary = parseSummary(await chatJson(SUMMARY_SYSTEM, buildSummaryPrompt(input)));
  } catch (e) {
    if (e instanceof AiError) throw new HttpError(502, e.message);
    throw e;
  }
  if (!summary) throw new HttpError(502, 'A IA não devolveu um resumo válido. Tente de novo');
  return { month: input.month, generatedAt: new Date().toISOString(), ...summary };
}
