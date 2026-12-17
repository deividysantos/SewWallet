import { describe, expect, it } from 'vitest';
import { buildCommitments, type CommitmentTx } from '../src/domain/commitments';

const tx = (p: Partial<CommitmentTx>): CommitmentTx => ({
  id: Math.random().toString(36).slice(2),
  type: 'EXPENSE',
  status: 'PENDING',
  description: 'x',
  amount: 10000,
  date: '2026-12-10',
  cardId: null,
  invoiceId: null,
  installmentGroupId: null,
  installmentNumber: null,
  installmentTotal: null,
  recurrenceId: null,
  isForecast: false,
  ...p,
});

const parcela = (n: number, date: string, p: Partial<CommitmentTx> = {}) =>
  tx({ installmentGroupId: 'g1', installmentNumber: n, installmentTotal: 4, description: 'Notebook', amount: 30000, date, ...p });

describe('compromissos', () => {
  const today = '2026-12-16';

  it('agrupa as parcelas que faltam e soma o restante', () => {
    const r = buildCommitments({
      today,
      months: 4,
      invoices: [],
      txs: [
        parcela(1, '2026-11-10', { status: 'PAID' }),
        parcela(2, '2026-12-10'), // atrasada: cai no mês atual
        parcela(3, '2027-01-10'),
        parcela(4, '2027-02-10'),
      ],
    });
    expect(r.installments).toHaveLength(1);
    const g = r.installments[0]!;
    expect(g.remainingCount).toBe(3);
    expect(g.remainingAmount).toBe(90000);
    expect(g.nextNumber).toBe(2);
    expect(g.lastDate).toBe('2027-02-10');
    expect(r.months.map((m) => m.installments)).toEqual([30000, 30000, 30000, 0]);
    expect(r.totals.installmentsRemaining).toBe(90000);
  });

  it('compra parcelada no cartão pesa no vencimento da fatura, e fatura paga não conta', () => {
    const r = buildCommitments({
      today,
      months: 3,
      invoices: [
        { id: 'f1', dueDate: '2026-12-20', status: 'PAID' },
        { id: 'f2', dueDate: '2027-01-20', status: 'OPEN' },
      ],
      txs: [
        parcela(1, '2026-12-01', { invoiceId: 'f1', cardId: 'c1' }),
        parcela(2, '2026-12-28', { invoiceId: 'f2', cardId: 'c1' }),
      ],
    });
    expect(r.installments[0]!.remainingCount).toBe(1);
    expect(r.months.map((m) => m.installments)).toEqual([0, 30000, 0]);
  });

  it('despesas fixas por mês, ignorando receitas, previsões e avulsos', () => {
    const r = buildCommitments({
      today,
      months: 3,
      invoices: [],
      txs: [
        tx({ recurrenceId: 'r1', description: 'Aluguel', amount: 150000, date: '2026-12-20' }),
        tx({ recurrenceId: 'r1', description: 'Aluguel', amount: 150000, date: '2027-01-20' }),
        tx({ recurrenceId: 'r2', type: 'INCOME', amount: 500000, date: '2026-12-05' }),
        tx({ recurrenceId: 'r3', isForecast: true, amount: 9999, date: '2026-12-25' }),
        tx({ amount: 5000, date: '2026-12-22' }),
      ],
    });
    expect(r.fixed).toHaveLength(1);
    expect(r.fixed[0]).toMatchObject({ description: 'Aluguel', amount: 150000, nextDate: '2026-12-20' });
    expect(r.months.map((m) => m.fixed)).toEqual([150000, 150000, 0]);
    expect(r.totals.fixedPerMonth).toBe(150000);
  });
});
