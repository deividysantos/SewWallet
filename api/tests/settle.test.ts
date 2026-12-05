import { describe, expect, it } from 'vitest';
import { settleDates } from '../src/domain/settle';

const pending = (date: string, scheduledDate: string | null = null) => ({
  date,
  scheduledDate,
  status: 'PENDING' as const,
  paidAt: null,
});

describe('marcar como pago muda a data para o dia do pagamento', () => {
  it('adiantado: lançamento do fim do mês pago no meio vai para o dia do pagamento', () => {
    expect(settleDates(pending('2026-11-30'), 'PAID', '2026-11-15')).toEqual({
      date: '2026-11-15',
      scheduledDate: '2026-11-30',
      paidAt: '2026-11-15',
    });
  });

  it('atrasado: lançamento antigo pago hoje também vai para hoje', () => {
    expect(settleDates(pending('2026-11-02'), 'PAID', '2026-11-27')).toEqual({
      date: '2026-11-27',
      scheduledDate: '2026-11-02',
      paidAt: '2026-11-27',
    });
  });

  it('pago no próprio dia: nada muda', () => {
    expect(settleDates(pending('2026-11-27'), 'PAID', '2026-11-27')).toEqual({
      date: '2026-11-27',
      scheduledDate: null,
      paidAt: '2026-11-27',
    });
  });

  it('desmarcar volta para a data original', () => {
    const paid = { date: '2026-11-15', scheduledDate: '2026-11-30', status: 'PAID' as const, paidAt: '2026-11-15' };
    expect(settleDates(paid, 'PENDING', '2026-11-20')).toEqual({
      date: '2026-11-30',
      scheduledDate: null,
      paidAt: null,
    });
  });

  it('desmarcar e marcar de novo em outro dia guarda a data original, não a do pagamento anterior', () => {
    const back = settleDates(
      { date: '2026-11-15', scheduledDate: '2026-11-30', status: 'PAID', paidAt: '2026-11-15' },
      'PENDING',
      '2026-11-20',
    );
    expect(settleDates({ ...back, status: 'PENDING' }, 'PAID', '2026-11-20').scheduledDate).toBe('2026-11-30');
  });

  it('desmarcar o que foi pago no próprio dia mantém a data', () => {
    const paid = { date: '2026-11-27', scheduledDate: null, status: 'PAID' as const, paidAt: '2026-11-27' };
    expect(settleDates(paid, 'PENDING', '2026-11-28').date).toBe('2026-11-27');
  });

  it('sem mudança de status não mexe em nada', () => {
    const paid = { date: '2026-11-15', scheduledDate: '2026-11-30', status: 'PAID' as const, paidAt: '2026-11-15' };
    expect(settleDates(paid, 'PAID', '2026-11-27')).toEqual({
      date: '2026-11-15',
      scheduledDate: '2026-11-30',
      paidAt: '2026-11-15',
    });
  });
});
