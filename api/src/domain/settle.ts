import { fromDate, toDate, type DateStr } from '../lib/dates';

type Status = 'PENDING' | 'PAID';

export interface SettleDates {
  date: DateStr;
  /** Data original, guardada enquanto o lançamento está pago em outro dia. */
  scheduledDate: DateStr | null;
  paidAt: DateStr | null;
}

/**
 * Datas de um lançamento ao marcar como pago (ou voltar para pendente).
 *
 * Pago num dia diferente da data (adiantado ou atrasado): o lançamento vai para o dia do
 * pagamento, para o saldo de cada dia ficar certo, e a data original fica em `scheduledDate`.
 * Voltar para pendente devolve a data original. Nos fixos e parcelados só a ocorrência paga
 * muda; as próximas continuam nas suas datas.
 */
export function settleDates(
  current: { date: DateStr; scheduledDate: DateStr | null; status: Status; paidAt: DateStr | null },
  status: Status,
  paidOn: DateStr,
): SettleDates {
  // Sem mudança de status: as datas ficam como estão.
  if (status === current.status) {
    return { date: current.date, scheduledDate: current.scheduledDate, paidAt: current.paidAt };
  }
  if (status === 'PAID') {
    if (current.date === paidOn) return { date: paidOn, scheduledDate: current.scheduledDate, paidAt: paidOn };
    return { date: paidOn, scheduledDate: current.scheduledDate ?? current.date, paidAt: paidOn };
  }
  return { date: current.scheduledDate ?? current.date, scheduledDate: null, paidAt: null };
}

/** Estado de um lançamento do banco, no formato de [settleDates]. */
export function settleState(t: { date: Date; scheduledDate: Date | null; status: Status; paidAt: Date | null }) {
  return {
    date: fromDate(t.date),
    scheduledDate: t.scheduledDate ? fromDate(t.scheduledDate) : null,
    status: t.status,
    paidAt: t.paidAt ? fromDate(t.paidAt) : null,
  };
}

/** Campos para gravar o resultado de [settleDates]. */
export function settleData(next: SettleDates) {
  return {
    date: toDate(next.date),
    scheduledDate: next.scheduledDate ? toDate(next.scheduledDate) : null,
    paidAt: next.paidAt ? toDate(next.paidAt) : null,
  };
}
