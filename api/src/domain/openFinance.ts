import { z } from 'zod';
import { isDateStr, type DateStr } from '../lib/dates';
import type { PromptContext } from './notifications';

/** Transação como a Pluggy devolve (GET /v2/transactions). Só os campos usados. */
export interface PluggyTransaction {
  id: string;
  description: string;
  descriptionRaw?: string | null;
  /** Em reais. Conta: negativo = saiu. Cartão: positivo = compra. */
  amount: number;
  /** ISO (ex.: 2026-11-19T00:00:00.000Z). */
  date: string;
  type?: 'DEBIT' | 'CREDIT' | string | null;
  status?: 'POSTED' | 'PENDING' | string | null;
  category?: string | null;
  operationType?: string | null;
  merchant?: { name?: string | null; businessName?: string | null } | null;
  paymentData?: {
    payer?: { name?: string | null } | null;
    receiver?: { name?: string | null } | null;
  } | null;
  creditCardMetadata?: {
    installmentNumber?: number | null;
    totalInstallments?: number | null;
    totalAmount?: number | null;
    purchaseDate?: string | null;
    cardNumber?: string | null;
  } | null;
}

/** Movimentação já no formato do app. */
export interface OfMovement {
  type: 'EXPENSE' | 'INCOME';
  channel: 'CARD' | 'PIX' | 'DEBIT' | 'OTHER';
  /** Centavos, positivo. Compra parcelada nova (parcela 1): valor TOTAL, com [installments]. */
  amount: number;
  date: DateStr;
  merchant: string | null;
  description: string;
  /** Total de parcelas, quando a transação é a 1ª parcela de uma compra parcelada. */
  installments: number | null;
  /** "3/10" quando é parcela. */
  installment: string | null;
  installmentNumber: number | null;
  /** Valor desta parcela (centavos), quando parcelada. */
  installmentAmount: number | null;
  pluggyCategory: string | null;
}

export type OfNormalized = { ignore: true; reason: string } | ({ ignore: false } & OfMovement);

const cents = (reais: number) => Math.round(Math.abs(reais) * 100);

const dateOf = (iso: string | null | undefined): DateStr | null => {
  const d = iso?.slice(0, 10);
  return d && isDateStr(d) ? d : null;
};

/** Pagamento da fatura visto do lado do cartão: já é tratado pelo débito na conta. */
const CARD_PAYMENT = /pagamento\s+(recebido|efetuado|de\s+fatura|fatura)|pgto\s+fatura|credit card payment/i;

/**
 * Converte a transação da Pluggy. `accountType` é o da conta na Pluggy (BANK ou CREDIT).
 * Conta: valor negativo = saída. Cartão: positivo = compra, negativo = estorno/crédito.
 */
export function normalizePluggyTransaction(t: PluggyTransaction, accountType: 'BANK' | 'CREDIT'): OfNormalized {
  if (!Number.isFinite(t.amount) || t.amount === 0) return { ignore: true, reason: 'Transação sem valor' };
  const onCard = accountType === 'CREDIT';
  const cc = t.creditCardMetadata ?? null;
  const text = `${t.description ?? ''} ${t.descriptionRaw ?? ''} ${t.category ?? ''}`;
  if (onCard && t.amount < 0 && CARD_PAYMENT.test(text)) {
    return { ignore: true, reason: 'Pagamento da fatura (lançado pela conta que paga o cartão)' };
  }
  const type: 'EXPENSE' | 'INCOME' = onCard ? (t.amount > 0 ? 'EXPENSE' : 'INCOME') : t.amount < 0 ? 'EXPENSE' : 'INCOME';
  const date = (onCard ? dateOf(cc?.purchaseDate) : null) ?? dateOf(t.date);
  if (!date) return { ignore: true, reason: 'Transação sem data' };

  const n = cc?.installmentNumber ?? null;
  const total = cc?.totalInstallments ?? null;
  const parcelled = onCard && n != null && total != null && total >= 2;
  const each = cents(t.amount);
  // 1ª parcela: vira a compra inteira (o app cria todas as parcelas). Demais: só esta parcela.
  const firstOfMany = parcelled && n === 1;
  const totalAmount = firstOfMany ? (cc?.totalAmount ? cents(cc.totalAmount) : each * total!) : each;

  const merchant =
    t.merchant?.businessName?.trim() ||
    t.merchant?.name?.trim() ||
    (type === 'EXPENSE' ? t.paymentData?.receiver?.name?.trim() : t.paymentData?.payer?.name?.trim()) ||
    null;
  const op = (t.operationType ?? '').toUpperCase();
  const channel = onCard ? 'CARD' : op.includes('PIX') ? 'PIX' : op ? 'DEBIT' : /\bpix\b/i.test(text) ? 'PIX' : 'OTHER';

  return {
    ignore: false,
    type,
    channel,
    amount: totalAmount,
    date,
    merchant,
    description: (t.description || t.descriptionRaw || merchant || 'Lançamento').trim().slice(0, 200),
    installments: firstOfMany ? total : null,
    installment: parcelled ? `${n}/${total}` : null,
    installmentNumber: parcelled ? n : null,
    installmentAmount: parcelled ? each : null,
    pluggyCategory: t.category?.trim() || null,
  };
}

const CATEGORIZE_PROMPT = `Você categoriza lançamentos de um app pessoal de finanças.
Recebe UMA transação lida do banco pelo Open Finance e devolve SOMENTE um JSON válido, sem markdown.

Regras:
- "description": descrição curta e legível para o lançamento (ex.: "Posto Shell", "Pix para João"), em português, primeira letra maiúscula, sem valores nem datas. Limpe códigos do banco ("COMPRA CARTAO", "PIX ENVIADO", números).
- "categoryId": escolha entre as categorias do tipo certo (despesa para EXPENSE, receita para INCOME). Prefira a categoria usada nos exemplos do histórico para o mesmo estabelecimento ou um parecido. A "categoriaDoBanco" é só uma pista. Se nenhuma servir com segurança, null.
- "confidence": de 0 a 1, sua confiança na categoria.
- Nunca invente ids.

Formato: { "description": string, "categoryId": string | null, "confidence": number | null }`;

/** Mensagens para categorizar uma transação do Open Finance sem vínculo. */
export function buildCategorizePrompt(m: OfMovement, rawText: string, ctx: PromptContext): { system: string; user: string } {
  const user = [
    'Categorias do usuário:',
    JSON.stringify(m.type === 'INCOME' ? ctx.categories.INCOME : ctx.categories.EXPENSE),
    '',
    'Exemplos do histórico (como o usuário costuma categorizar):',
    JSON.stringify(ctx.history),
    '',
    'Transação:',
    JSON.stringify(
      {
        tipo: m.type,
        valor: (m.amount / 100).toFixed(2),
        data: m.date,
        descricaoDoBanco: rawText,
        estabelecimento: m.merchant,
        categoriaDoBanco: m.pluggyCategory,
        cartao: m.channel === 'CARD',
        parcela: m.installment,
      },
      null,
      1,
    ),
  ].join('\n');
  return { system: CATEGORIZE_PROMPT, user };
}

const categorizeSchema = z.object({
  description: z.string().nullish(),
  categoryId: z.string().nullish(),
  confidence: z.number().nullish(),
});

/** Valida a categorização: categoria tem que existir e ser do tipo certo. */
export function parseCategorizeResult(raw: unknown, type: 'EXPENSE' | 'INCOME', ctx: PromptContext) {
  const r = categorizeSchema.parse(raw);
  const cats = type === 'INCOME' ? ctx.categories.INCOME : ctx.categories.EXPENSE;
  const categoryId = r.categoryId && cats.some((c) => c.id === r.categoryId) ? r.categoryId : null;
  return {
    description: r.description?.trim() ? r.description.trim().slice(0, 200) : null,
    categoryId,
    confidence: r.confidence != null && Number.isFinite(r.confidence) ? Math.max(0, Math.min(1, r.confidence)) : null,
  };
}
