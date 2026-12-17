import { describe, expect, it } from 'vitest';
import { buildSummaryPrompt, parseSummary, type SummaryInput } from '../src/domain/monthSummary';

const input: SummaryInput = {
  month: '2026-12-01',
  today: '2026-12-16',
  inProgress: true,
  income: { projected: 800000, realized: 500000, previousMonth: 750000 },
  expense: { projected: 600000, realized: 350000, previousMonth: 520000, averageLast3: 540000 },
  balanceMonthEnd: 1234567,
  topExpenses: [{ name: 'Mercado', total: 120000, previous: 90000, average: 95000 }],
  budgets: [{ name: 'Mercado', budget: 100000, spent: 120000, status: 'over' }],
  unbudgeted: [{ name: 'Presentes', total: 30000 }],
  commitments: [{ month: '2027-01-01', installments: 45000, fixed: 200000 }],
  invoicesDue: [{ cardName: 'Nubank', total: 98000, dueDate: '2026-12-20', status: 'OPEN' }],
};

describe('resumo do mês pela IA', () => {
  it('monta o texto com os valores já em reais', () => {
    const p = buildSummaryPrompt(input).replace(/ /g, ' ');
    expect(p).toContain('2026-12 (hoje é 2026-12-16; mês em andamento)');
    expect(p).toContain('Saldo das contas no fim do mês: R$ 12.345,67');
    expect(p).toContain('- Mercado: R$ 1.200,00 | R$ 900,00 | R$ 950,00');
    expect(p).toContain('- Mercado: R$ 1.000,00 | R$ 1.200,00 | over');
    expect(p).toContain('- Nubank: R$ 980,00 em 2026-12-20 (OPEN)');
    expect(p).toContain('2027-01: parcelas R$ 450,00, fixos R$ 2.000,00');
  });

  it('não lista o que não existe', () => {
    const p = buildSummaryPrompt({ ...input, budgets: [], unbudgeted: [], commitments: [], invoicesDue: [], topExpenses: [] });
    expect(p).not.toContain('Orçamentos');
    expect(p).not.toContain('Compromissos');
    expect(p).not.toContain('Faturas');
  });

  it('valida a resposta da IA e descarta lixo', () => {
    expect(
      parseSummary({
        headline: ' Mês no azul ',
        highlights: ['Mercado subiu 33%', '', 5, 'Receitas cresceram'],
        attention: 'não é lista',
        tip: '',
      }),
    ).toEqual({ headline: 'Mês no azul', highlights: ['Mercado subiu 33%', 'Receitas cresceram'], attention: [], tip: null });
    expect(parseSummary({ highlights: ['sem frase principal'] })).toBeNull();
    expect(parseSummary('texto')).toBeNull();
    expect(parseSummary(null)).toBeNull();
  });
});
