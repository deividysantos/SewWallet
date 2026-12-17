import { describe, expect, it } from 'vitest';
import { currentValue, groupOf, normalizeInvestment, rateLabel, summarize } from '../src/domain/investments';

describe('investimentos da Pluggy', () => {
  it('converte reais em centavos e ignora campo vazio', () => {
    const f = normalizeInvestment({
      id: 'a',
      name: ' ITAUSA PN ',
      code: 'ITSA4',
      type: 'EQUITY',
      subtype: 'STOCK',
      quantity: 100,
      value: 10.29,
      amount: 1029,
      amountOriginal: 980.5,
      date: '2026-12-15T00:00:00.000Z',
      dueDate: null,
      rate: null,
    });
    expect(f).toMatchObject({
      name: 'ITAUSA PN',
      code: 'ITSA4',
      quantity: 100,
      amount: 102900,
      invested: 98050,
      balance: null,
      refDate: '2026-12-15',
      dueDate: null,
    });
    expect(f.unitValue).toBeCloseTo(1029, 5);
  });

  it('sem nome usa o código; sem os dois, um nome genérico', () => {
    expect(normalizeInvestment({ id: 'a', code: 'HGLG11' }).name).toBe('HGLG11');
    expect(normalizeInvestment({ id: 'a' }).name).toBe('Investimento');
  });

  it('classifica nos grupos da aba', () => {
    expect(groupOf('FIXED_INCOME', 'CDB')).toBe('FIXED_INCOME');
    expect(groupOf('FIXED_INCOME', 'TREASURY')).toBe('TREASURY');
    expect(groupOf('EQUITY', 'STOCK')).toBe('STOCK');
    expect(groupOf('EQUITY', 'REAL_ESTATE_FUND')).toBe('FII');
    expect(groupOf('MUTUAL_FUND', 'MULTIMARKET_FUND')).toBe('FUND');
    expect(groupOf('SECURITY', 'PGBL')).toBe('PENSION');
    expect(groupOf('ETF', 'ETF')).toBe('ETF');
    expect(groupOf('COE', null)).toBe('COE');
    expect(groupOf('EQUITY', 'OPTION')).toBe('OTHER');
    expect(groupOf(null, null)).toBe('OTHER');
  });

  it('escreve a remuneração contratada', () => {
    const r = (rate: number | null, rateType: string | null, fixedAnnualRate: number | null) =>
      rateLabel({ rate, rateType, fixedAnnualRate });
    expect(r(110, 'CDI', null)).toBe('110% do CDI');
    expect(r(100, 'SELIC', null)).toBe('100% do SELIC');
    expect(r(null, 'IPCA', 6)).toBe('IPCA + 6% a.a.');
    expect(r(6.5, 'IPCA', null)).toBe('IPCA + 6,5% a.a.');
    expect(r(null, null, 12.5)).toBe('12,5% a.a.');
    expect(r(null, null, null)).toBeNull();
  });

  it('valor atual: bruto, depois saldo, depois quantidade × preço', () => {
    expect(currentValue({ amount: 500, balance: 400, quantity: 1, unitValue: 100 })).toBe(500);
    expect(currentValue({ amount: null, balance: 400, quantity: 1, unitValue: 100 })).toBe(400);
    expect(currentValue({ amount: null, balance: null, quantity: 10, unitValue: 1029.5 })).toBe(10295);
    expect(currentValue({ amount: null, balance: null, quantity: null, unitValue: null })).toBe(0);
  });

  it('totais por grupo: investido só soma quem informa, e o atual comparável acompanha', () => {
    const s = summarize([
      { group: 'STOCK', current: 120000, invested: 100000 },
      { group: 'STOCK', current: 50000, invested: null },
      { group: 'FIXED_INCOME', current: 300000, invested: 280000 },
    ]);
    expect(s.current).toBe(470000);
    expect(s.invested).toBe(380000);
    expect(s.currentWithInvested).toBe(420000);
    expect(s.count).toBe(3);
    expect(s.groups.map((g) => g.group)).toEqual(['FIXED_INCOME', 'STOCK']);
    expect(s.groups[1]).toMatchObject({ current: 170000, invested: 100000, currentWithInvested: 120000, count: 2 });
  });
});
