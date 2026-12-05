import { z } from 'zod';
import type { DateStr } from '../lib/dates';

/**
 * Vínculo pela IA: uma movimentação vista pelo banco (notificação ou Open Finance) é comparada
 * com os lançamentos que podem ser ela (contas a pagar/receber, previsões, faturas, compras no
 * cartão, a mesma movimentação na outra origem). A IA escolhe no máximo um; o usuário aprova.
 */

export type CandidateKind = 'TRANSACTION' | 'FORECAST' | 'INVOICE' | 'SUGGESTION';

/** A movimentação que chegou do banco. */
export interface Movement {
  source: 'NOTIFICATION' | 'OPEN_FINANCE';
  type: 'EXPENSE' | 'INCOME' | 'TRANSFER';
  /** Centavos, positivo. */
  amount: number;
  date: DateStr;
  description: string | null;
  merchant: string | null;
  /** Nome da conta ou do cartão onde aconteceu. */
  where: string | null;
  onCard: boolean;
  /** Parcela (Open Finance, cartão): "3/10". */
  installment: string | null;
  /** Texto original (notificação ou descrição crua do banco). */
  raw: string | null;
}

/** Lançamento que pode ser a movimentação. */
export interface Candidate {
  kind: CandidateKind;
  /** Id real (lançamento, previsão, fatura ou sugestão). */
  id: string;
  description: string;
  /** Centavos. Previsão: o que falta abater. Fatura: o que falta pagar. */
  amount: number;
  /** Vencimento / data do lançamento / data da compra. */
  date: DateStr;
  status: 'PENDING' | 'PAID' | null;
  where: string | null;
  category: string | null;
  installment: string | null;
}

const SYSTEM_PROMPT = `Você concilia lançamentos de um app pessoal de finanças.
Recebe UMA movimentação que o banco informou (notificação do app do banco ou Open Finance) e uma lista de candidatos já cadastrados no app.
Diga qual candidato é a MESMA movimentação, ou nenhum. Responda SOMENTE um JSON válido, sem markdown.

Tipos de candidato:
- "TRANSACTION" com status "PENDING": conta a pagar/receber ainda em aberto. A movimentação é o pagamento/recebimento dela. Pode ter sido paga antes ou depois do vencimento, e o valor pode ser um pouco diferente (juros, multa, desconto, conta de consumo).
- "TRANSACTION" com status "PAID": já lançado e pago (o usuário já registrou). Só é a mesma se valor e data forem praticamente iguais.
- "TRANSACTION" em cartão: compra já lançada. Mesma compra: mesmo valor (ou valor da parcela) e data da compra igual ou 1-2 dias de diferença.
- "FORECAST": previsão (valor estimado, ex.: "Mercado do mês"). A movimentação abate a previsão se for do mesmo assunto; o valor costuma ser diferente.
- "INVOICE": fatura de cartão. A movimentação é o pagamento da fatura se for um débito na conta que paga o cartão, perto do vencimento, e a descrição falar de pagamento de fatura/cartão.
- "SUGGESTION": a mesma movimentação já chegou pela outra origem (notificação x Open Finance) e espera aprovação. Mesma movimentação: mesmo valor e mesma data (ou 1 dia).

Regras:
- Na dúvida entre dois candidatos parecidos, ou se nenhum for claramente a mesma movimentação, devolva null.
- Descrição e nome do estabelecimento ajudam muito: "CEMIG" combina com "Conta de luz", "PIX JOAO" com "Aluguel" só se houver outro indício (valor igual, data perto).
- Valor muito diferente (mais de 20%) só vale para previsão ou conta de consumo com descrição que combina.
- Use somente os ids da lista ("c1", "c2"...). Nunca invente.

Formato da resposta:
{ "matchId": "c1" | null, "confidence": number (0 a 1), "reason": string (curto, em português, explicando a escolha) }`;

const kindLabel: Record<CandidateKind, string> = {
  TRANSACTION: 'TRANSACTION',
  FORECAST: 'FORECAST',
  INVOICE: 'INVOICE',
  SUGGESTION: 'SUGGESTION',
};

const reais = (cents: number) => (cents / 100).toFixed(2);

/** Mensagens para a IA. Os candidatos viram "c1", "c2"... (a IA não vê nem inventa ids reais). */
export function buildLinkPrompt(m: Movement, candidates: Candidate[]): { system: string; user: string } {
  const movement = {
    origem: m.source === 'OPEN_FINANCE' ? 'Open Finance' : 'notificação do banco',
    tipo: m.type === 'INCOME' ? 'entrada' : m.type === 'EXPENSE' ? 'saída' : 'transferência',
    valor: reais(m.amount),
    data: m.date,
    descricao: m.description,
    estabelecimento: m.merchant,
    onde: m.where,
    cartao: m.onCard,
    parcela: m.installment,
    textoOriginal: m.raw,
  };
  const list = candidates.map((c, i) => ({
    id: `c${i + 1}`,
    tipo: kindLabel[c.kind],
    status: c.status,
    descricao: c.description,
    valor: reais(c.amount),
    data: c.date,
    onde: c.where,
    categoria: c.category,
    parcela: c.installment,
  }));
  const user = ['Movimentação do banco:', JSON.stringify(movement, null, 1), '', 'Candidatos:', JSON.stringify(list, null, 1)].join(
    '\n',
  );
  return { system: SYSTEM_PROMPT, user };
}

const linkSchema = z.object({
  matchId: z.string().nullish(),
  confidence: z.number().nullish(),
  reason: z.string().nullish(),
});

export interface LinkResult {
  match: Candidate | null;
  confidence: number | null;
  reason: string | null;
}

/** Valida a resposta: id fora da lista vira "sem vínculo". */
export function parseLinkResult(raw: unknown, candidates: Candidate[]): LinkResult {
  const r = linkSchema.parse(raw);
  const reason = r.reason?.trim() ? r.reason.trim().slice(0, 300) : null;
  const confidence = r.confidence != null && Number.isFinite(r.confidence) ? Math.max(0, Math.min(1, r.confidence)) : null;
  const m = r.matchId?.trim().match(/^c(\d+)$/);
  const idx = m ? Number(m[1]) - 1 : -1;
  const match = idx >= 0 && idx < candidates.length ? candidates[idx] : null;
  return { match, confidence: match ? confidence : null, reason };
}

/** Até quantos candidatos vão para a IA (os mais parecidos primeiro). */
export const MAX_CANDIDATES = 25;

const dayMs = 86_400_000;
const daysBetween = (a: DateStr, b: DateStr) => Math.abs(Date.parse(a) - Date.parse(b)) / dayMs;

/**
 * Ordena pelos mais prováveis (valor e data perto) e corta em [MAX_CANDIDATES].
 * Sugestões da outra origem e lançamentos de valor exato vêm primeiro.
 */
export function rankCandidates(m: Movement, list: Candidate[]): Candidate[] {
  const score = (c: Candidate) => {
    const diff = Math.abs(c.amount - m.amount) / Math.max(m.amount, 1);
    const exact = c.amount === m.amount ? -1 : 0;
    const days = daysBetween(c.date, m.date);
    return exact + diff * 3 + days / 30 + (c.kind === 'SUGGESTION' ? -2 : 0);
  };
  return [...list].sort((a, b) => score(a) - score(b)).slice(0, MAX_CANDIDATES);
}
