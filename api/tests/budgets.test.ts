import { describe, expect, it } from 'vitest';
import { budgetHistory, budgetStatus, buildBudgetSummary, monthElapsed } from '../src/domain/budgets';
import type { CategoryTx } from '../src/domain/categories';
import { matchEntries, type OfxEntry } from '../src/domain/ofx';

const tx = (over: Partial<CategoryTx>): CategoryTx => ({
  id: Math.random().toString(36),
  type: 'EXPENSE',
  status: 'PAID',
  amount: 1000,
  date: '2026-11-05',
  cardId: null,
  categoryId: 'food',
  paysInvoiceId: null,
  invoiceDueDate: null,
  ...over,
});

const categories = new Map([
  ['food', { name: 'Mercado', color: null, icon: null }],
  ['fun', { name: 'Lazer', color: null, icon: null }],
  ['car', { name: 'Carro', color: null, icon: null }],
]);

describe('monthElapsed', () => {
  it('conta o dia de hoje', () => {
    expect(monthElapsed('2026-11-01', '2026-11-30', '2026-11-15')).toBeCloseTo(0.5);
    expect(monthElapsed('2026-11-01', '2026-11-30', '2026-10-31')).toBe(0);
    expect(monthElapsed('2026-11-01', '2026-11-30', '2026-12-01')).toBe(1);
  });
});

describe('budgetStatus', () => {
  it('passou do orçado, chegou a 80%, acima do ritmo ou ok', () => {
    expect(budgetStatus(1000, 1100, 1100, 500)).toBe('over');
    expect(budgetStatus(1000, 800, 100, 500)).toBe('warning');
    expect(budgetStatus(1000, 700, 600, 500)).toBe('pace');
    expect(budgetStatus(1000, 700, 400, 500)).toBe('ok');
  });
});

describe('buildBudgetSummary', () => {
  const txs = [
    tx({ amount: 30000, categoryId: 'food' }),
    tx({ amount: 25000, categoryId: 'food', status: 'PENDING', date: '2026-11-25' }),
    // Compra no cartão conta pela data da compra; estorno abate.
    tx({ amount: 5000, categoryId: 'fun', cardId: 'c1', date: '2026-11-10' }),
    tx({ amount: 1000, categoryId: 'fun', cardId: 'c1', type: 'INCOME', date: '2026-11-11' }),
    // Pagamento de fatura e outro mês não entram.
    tx({ amount: 9999, categoryId: null, paysInvoiceId: 'inv' }),
    tx({ amount: 7777, categoryId: 'food', date: '2026-10-30' }),
    // Sem orçamento.
    tx({ amount: 4000, categoryId: 'car' }),
  ];

  const s = buildBudgetSummary({
    txs,
    budgets: [
      { categoryId: 'food', amount: 50000 },
      { categoryId: 'fun', amount: 20000 },
    ],
    categories,
    month: '2026-11-19',
    today: '2026-11-15',
  });

  it('soma previsto e realizado por categoria', () => {
    const food = s.items.find((i) => i.categoryId === 'food')!;
    expect(food.spent).toBe(55000);
    expect(food.realized).toBe(30000);
    expect(food.remaining).toBe(-5000);
    expect(food.status).toBe('over');
    const fun = s.items.find((i) => i.categoryId === 'fun')!;
    expect(fun.spent).toBe(4000);
    expect(fun.expected).toBe(10000);
    expect(fun.status).toBe('ok');
  });

  it('estourados primeiro, totais e gasto fora do orçamento', () => {
    expect(s.items[0].categoryId).toBe('food');
    expect(s.totals.budget).toBe(70000);
    expect(s.totals.spent).toBe(59000);
    expect(s.unbudgeted).toEqual([{ categoryId: 'car', name: 'Carro', color: null, icon: null, total: 4000 }]);
  });

  it('histórico mês a mês', () => {
    const h = budgetHistory(txs, ['food'], '2026-11-01', 2, '2026-11-15');
    expect(h.map((x) => x.total)).toEqual([7777, 55000]);
  });
});

describe('matchEntries com nearDays (extrato de conta)', () => {
  const entry = (over: Partial<OfxEntry>): OfxEntry => ({
    index: 0,
    fitId: 'f1',
    memo: 'Conta de luz',
    name: 'Conta de luz',
    date: '2026-11-10',
    amount: 12000,
    type: 'EXPENSE',
    installment: null,
    isPayment: false,
    ...over,
  });
  const existing = (over: Partial<{ id: string; date: string; amount: number; type: string }>) => ({
    id: 'x',
    type: 'EXPENSE',
    amount: 12000,
    date: '2026-11-10',
    externalId: null,
    installmentNumber: null,
    installmentTotal: null,
    ...over,
  });

  it('casa o mesmo valor a poucos dias, o mais perto primeiro', () => {
    const m = matchEntries(
      [entry({})],
      [existing({ id: 'far', date: '2026-11-13' }), existing({ id: 'near', date: '2026-11-09' })],
      { nearDays: 3 },
    );
    expect(m.get(0)?.item.id).toBe('near');
    expect(m.get(0)?.reason).toBe('nearDate');
  });

  it('sem nearDays (fatura) não casa por proximidade', () => {
    expect(matchEntries([entry({})], [existing({ date: '2026-11-09' })]).size).toBe(0);
  });

  it('longe demais não casa', () => {
    expect(matchEntries([entry({})], [existing({ date: '2026-11-20' })], { nearDays: 3 }).size).toBe(0);
  });
});
