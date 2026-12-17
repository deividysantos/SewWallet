import { addMonths, startOfMonth, type DateStr } from '../lib/dates';

/** Dados mínimos de um lançamento para ver o que já está comprometido nos próximos meses. */
export interface CommitmentTx {
  id: string;
  type: 'INCOME' | 'EXPENSE' | 'TRANSFER';
  status: 'PENDING' | 'PAID';
  description: string;
  amount: number;
  date: DateStr;
  cardId: string | null;
  invoiceId: string | null;
  installmentGroupId: string | null;
  installmentNumber: number | null;
  installmentTotal: number | null;
  recurrenceId: string | null;
  isForecast: boolean;
}

export interface CommitmentInvoice {
  id: string;
  dueDate: DateStr;
  status: 'OPEN' | 'CLOSED' | 'PAID' | 'OVERDUE';
}

export interface InstallmentGroup {
  groupId: string;
  description: string;
  cardId: string | null;
  /** Valor da próxima parcela. */
  amount: number;
  /** Número da próxima parcela e total (ex.: 4 de 10). */
  nextNumber: number | null;
  total: number | null;
  /** Parcelas que ainda faltam pagar. */
  remainingCount: number;
  /** Soma do que falta pagar. */
  remainingAmount: number;
  nextDate: DateStr;
  lastDate: DateStr;
}

export interface FixedExpense {
  recurrenceId: string;
  description: string;
  cardId: string | null;
  /** Valor da próxima ocorrência. */
  amount: number;
  nextDate: DateStr;
}

export interface CommitmentMonth {
  /** Primeiro dia do mês. */
  month: DateStr;
  installments: number;
  fixed: number;
  total: number;
}

export interface CommitmentsReport {
  months: CommitmentMonth[];
  installments: InstallmentGroup[];
  fixed: FixedExpense[];
  totals: {
    /** Tudo o que falta pagar de parcelas, até a última. */
    installmentsRemaining: number;
    /** Soma do valor mensal dos fixos. */
    fixedPerMonth: number;
  };
}

/** Em que data o lançamento pesa no bolso: compra no cartão, no vencimento da fatura. */
function payDate(tx: CommitmentTx, invoices: Map<string, CommitmentInvoice>): DateStr {
  return (tx.invoiceId ? invoices.get(tx.invoiceId)?.dueDate : undefined) ?? tx.date;
}

/** Ainda falta pagar: pendente, ou compra de uma fatura que não foi paga. */
function isOpen(tx: CommitmentTx, invoices: Map<string, CommitmentInvoice>): boolean {
  if (tx.invoiceId) {
    const inv = invoices.get(tx.invoiceId);
    return !inv || inv.status !== 'PAID';
  }
  return tx.status === 'PENDING';
}

/**
 * Compromissos já assumidos: parcelas que faltam e despesas fixas, mês a mês a partir do mês
 * de `today`. Atrasados entram no mês atual (o dinheiro ainda vai sair).
 */
export function buildCommitments(params: {
  txs: CommitmentTx[];
  invoices: CommitmentInvoice[];
  today: DateStr;
  months: number;
}): CommitmentsReport {
  const { txs, today, months } = params;
  const invoices = new Map(params.invoices.map((i) => [i.id, i]));
  const first = startOfMonth(today);
  const bucket = (d: DateStr) => (d < first ? first : startOfMonth(d));

  const open = txs
    .filter((t) => t.type === 'EXPENSE' && !t.isForecast && isOpen(t, invoices))
    .map((t) => ({ t, when: payDate(t, invoices) }))
    .sort((a, b) => (a.when < b.when ? -1 : a.when > b.when ? 1 : 0));

  const isInstallment = (t: CommitmentTx) => !!t.installmentGroupId && (t.installmentTotal ?? 0) > 1;

  const groups = new Map<string, typeof open>();
  const fixedGroups = new Map<string, typeof open>();
  for (const row of open) {
    if (isInstallment(row.t)) {
      const list = groups.get(row.t.installmentGroupId!) ?? [];
      list.push(row);
      groups.set(row.t.installmentGroupId!, list);
    } else if (row.t.recurrenceId) {
      const list = fixedGroups.get(row.t.recurrenceId) ?? [];
      list.push(row);
      fixedGroups.set(row.t.recurrenceId, list);
    }
  }

  const installments: InstallmentGroup[] = [...groups.entries()]
    .map(([groupId, rows]) => {
      const next = rows[0]!;
      return {
        groupId,
        description: next.t.description,
        cardId: next.t.cardId,
        amount: next.t.amount,
        nextNumber: next.t.installmentNumber,
        total: next.t.installmentTotal,
        remainingCount: rows.length,
        remainingAmount: rows.reduce((s, r) => s + r.t.amount, 0),
        nextDate: next.when,
        lastDate: rows[rows.length - 1]!.when,
      };
    })
    .sort((a, b) => (a.nextDate < b.nextDate ? -1 : a.nextDate > b.nextDate ? 1 : b.amount - a.amount));

  const fixed: FixedExpense[] = [...fixedGroups.entries()]
    .map(([recurrenceId, rows]) => {
      const next = rows[0]!;
      return {
        recurrenceId,
        description: next.t.description,
        cardId: next.t.cardId,
        amount: next.t.amount,
        nextDate: next.when,
      };
    })
    .sort((a, b) => b.amount - a.amount);

  const list: CommitmentMonth[] = Array.from({ length: months }, (_, i) => ({
    month: addMonths(first, i),
    installments: 0,
    fixed: 0,
    total: 0,
  }));
  const byMonth = new Map(list.map((m) => [m.month, m]));
  for (const row of open) {
    const month = byMonth.get(bucket(row.when));
    if (!month) continue;
    if (isInstallment(row.t)) month.installments += row.t.amount;
    else if (row.t.recurrenceId) month.fixed += row.t.amount;
  }
  for (const m of list) m.total = m.installments + m.fixed;

  return {
    months: list,
    installments,
    fixed,
    totals: {
      installmentsRemaining: installments.reduce((s, g) => s + g.remainingAmount, 0),
      fixedPerMonth: fixed.reduce((s, f) => s + f.amount, 0),
    },
  };
}
