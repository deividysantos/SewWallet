import { addMonths, endOfMonth, startOfMonth, toDate, type DateStr } from '../lib/dates';
import { sumByCategory, type CategoryInfo, type CategoryTx } from './categories';

/** Situação do orçamento no mês. */
export type BudgetStatus = 'ok' | 'pace' | 'warning' | 'over';

export interface BudgetRow {
  categoryId: string;
  name: string;
  color: string | null;
  icon: string | null;
  /** Orçado para o mês. */
  budget: number;
  /** Gasto previsto (pagos + pendentes + compras no cartão, com previsões se pedido). */
  spent: number;
  /** Só o que já aconteceu. */
  realized: number;
  remaining: number;
  /** spent / budget. */
  ratio: number;
  /** Quanto "deveria" ter sido gasto até hoje, no ritmo do mês (proporcional aos dias). */
  expected: number;
  /**
   * over: passou do orçado; warning: chegou a 80%; pace: abaixo de 80% mas o realizado
   * está acima do ritmo do mês; ok: dentro.
   */
  status: BudgetStatus;
}

export interface BudgetSummary {
  from: DateStr;
  to: DateStr;
  /** Fração do mês que já passou (0 no futuro, 1 no passado). */
  elapsed: number;
  totals: { budget: number; spent: number; realized: number; remaining: number; expected: number };
  items: BudgetRow[];
  /** Categorias de despesa com gasto no mês e sem orçamento. */
  unbudgeted: { categoryId: string | null; name: string; color: string | null; icon: string | null; total: number }[];
}

const dayMs = 86_400_000;

/** Fração do mês [from, to] que já passou em `today` (contando o dia de hoje). */
export function monthElapsed(from: DateStr, to: DateStr, today: DateStr): number {
  if (today < from) return 0;
  if (today > to) return 1;
  const days = (toDate(to).getTime() - toDate(from).getTime()) / dayMs + 1;
  const passed = (toDate(today).getTime() - toDate(from).getTime()) / dayMs + 1;
  return passed / days;
}

export function budgetStatus(budget: number, spent: number, realized: number, expected: number): BudgetStatus {
  if (budget <= 0) return spent > 0 ? 'over' : 'ok';
  if (spent > budget) return 'over';
  if (spent >= budget * 0.8) return 'warning';
  if (realized > expected) return 'pace';
  return 'ok';
}

const statusOrder: Record<BudgetStatus, number> = { over: 0, warning: 1, pace: 2, ok: 3 };

/** Orçado × gasto de cada categoria com orçamento, no mês de `month`. */
export function buildBudgetSummary(params: {
  txs: CategoryTx[];
  budgets: { categoryId: string; amount: number }[];
  categories: Map<string, CategoryInfo & { kind?: string }>;
  month: DateStr;
  today: DateStr;
}): BudgetSummary {
  const { txs, budgets, categories, today } = params;
  const from = startOfMonth(params.month);
  const to = endOfMonth(from);
  const base = { kind: 'EXPENSE' as const, cardDate: 'purchase' as const, today };
  const projected = sumByCategory(txs, from, to, { ...base, basis: 'projected' });
  const realized = sumByCategory(txs, from, to, { ...base, basis: 'realized' });
  const elapsed = monthElapsed(from, to, today);

  const items: BudgetRow[] = budgets
    .filter((b) => categories.has(b.categoryId))
    .map((b) => {
      const info = categories.get(b.categoryId)!;
      const spent = Math.max(0, projected.get(b.categoryId)?.total ?? 0);
      const real = Math.max(0, realized.get(b.categoryId)?.total ?? 0);
      const expected = Math.round(b.amount * elapsed);
      return {
        categoryId: b.categoryId,
        name: info.name,
        color: info.color,
        icon: info.icon,
        budget: b.amount,
        spent,
        realized: real,
        remaining: b.amount - spent,
        ratio: b.amount > 0 ? spent / b.amount : spent > 0 ? 1 : 0,
        expected,
        status: budgetStatus(b.amount, spent, real, expected),
      };
    })
    .sort((a, b) => statusOrder[a.status] - statusOrder[b.status] || b.ratio - a.ratio || a.name.localeCompare(b.name));

  const budgeted = new Set(items.map((i) => i.categoryId));
  const unbudgeted = [...projected.entries()]
    .filter(([id, s]) => s.total > 0 && !(id && budgeted.has(id)))
    .map(([id, s]) => {
      const info = id ? categories.get(id) : undefined;
      return {
        categoryId: id,
        name: info?.name ?? 'Sem categoria',
        color: info?.color ?? null,
        icon: info?.icon ?? null,
        total: s.total,
      };
    })
    .sort((a, b) => b.total - a.total);

  const sum = (f: (i: BudgetRow) => number) => items.reduce((s, i) => s + f(i), 0);
  return {
    from,
    to,
    elapsed,
    totals: {
      budget: sum((i) => i.budget),
      spent: sum((i) => i.spent),
      realized: sum((i) => i.realized),
      remaining: sum((i) => i.remaining),
      expected: sum((i) => i.expected),
    },
    items,
    unbudgeted,
  };
}

/** Gasto mês a mês (terminando em `month`) das categorias orçadas, para o histórico. */
export function budgetHistory(
  txs: CategoryTx[],
  categoryIds: string[],
  month: DateStr,
  months: number,
  today: DateStr,
): { month: DateStr; byCategory: Record<string, number>; total: number }[] {
  const out: { month: DateStr; byCategory: Record<string, number>; total: number }[] = [];
  for (let i = months - 1; i >= 0; i--) {
    const start = startOfMonth(addMonths(month, -i));
    const sums = sumByCategory(txs, start, endOfMonth(start), {
      kind: 'EXPENSE',
      cardDate: 'purchase',
      basis: 'projected',
      today,
    });
    const byCategory: Record<string, number> = {};
    let total = 0;
    for (const id of categoryIds) {
      const v = Math.max(0, sums.get(id)?.total ?? 0);
      byCategory[id] = v;
      total += v;
    }
    out.push({ month: start, byCategory, total });
  }
  return out;
}
