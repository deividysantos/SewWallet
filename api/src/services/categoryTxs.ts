import type { CategoryTx } from '../domain/categories';
import type { Ledger, TxView } from './ledger';

/** Lançamentos do razão no formato dos relatórios por categoria (com o vencimento da fatura). */
export function categoryTxs(ledger: Ledger, txs: TxView[]): CategoryTx[] {
  const dueById = new Map(ledger.invoices.map((i) => [i.id, i.dueDate]));
  return txs.map((t) => ({
    isForecast: t.isForecast,
    id: t.id,
    type: t.type,
    status: t.status,
    amount: t.amount,
    date: t.date,
    cardId: t.cardId,
    categoryId: t.categoryId,
    paysInvoiceId: t.paysInvoiceId,
    invoiceDueDate: t.invoiceId ? (dueById.get(t.invoiceId) ?? null) : null,
  }));
}
