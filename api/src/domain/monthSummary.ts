import type { DateStr } from '../lib/dates';

/** Números do mês que a IA recebe para escrever o resumo (valores em centavos). */
export interface SummaryInput {
  /** Primeiro dia do mês resumido. */
  month: DateStr;
  today: DateStr;
  /** O mês ainda está em andamento (os "previstos" incluem o que falta acontecer). */
  inProgress: boolean;
  income: { projected: number; realized: number; previousMonth: number };
  expense: { projected: number; realized: number; previousMonth: number; averageLast3: number };
  /** Saldo das contas no fim do mês. */
  balanceMonthEnd: number;
  topExpenses: { name: string; total: number; previous: number; average: number }[];
  budgets: { name: string; budget: number; spent: number; status: string }[];
  unbudgeted: { name: string; total: number }[];
  /** Compromissos (parcelas e fixos) dos próximos meses. */
  commitments: { month: DateStr; installments: number; fixed: number }[];
  /** Faturas que vencem no mês. */
  invoicesDue: { cardName: string; total: number; dueDate: DateStr; status: string }[];
}

export interface MonthSummary {
  /** Uma frase com o retrato do mês. */
  headline: string;
  /** O que aconteceu de relevante (comparações, categorias que subiram ou caíram). */
  highlights: string[];
  /** O que merece atenção (orçamento estourado, mês seguinte apertado). */
  attention: string[];
  /** Uma sugestão prática, ou vazio. */
  tip: string | null;
}

export const SUMMARY_SYSTEM = `Você é o assistente de um app de finanças pessoais brasileiro e escreve o resumo do mês do usuário.
Responda SOMENTE com um JSON: {"headline": string, "highlights": string[], "attention": string[], "tip": string | null}.
Regras:
- Português do Brasil, tom direto e amigável, sem julgamento e sem jargão. Trate o usuário por "você".
- Use SOMENTE os números recebidos; nunca invente valores, categorias ou datas. Se um dado faltar, não comente.
- Os valores recebidos estão em centavos: escreva em reais, no formato "R$ 1.234,56".
- headline: uma frase (até 140 caracteres) com o retrato do mês (resultado entre receitas e despesas).
- highlights: de 2 a 4 itens curtos (uma frase cada) sobre o que mais mudou: categorias que subiram ou caíram em relação ao mês anterior ou à média, receitas, resultado.
- attention: de 0 a 3 itens sobre o que merece atenção: orçamentos estourados ou perto do limite, despesas sem orçamento relevantes, compromissos (parcelas e fixos) pesando nos próximos meses, fatura grande vencendo. Lista vazia se não houver nada.
- tip: uma sugestão prática e específica, ou null se não houver nada útil a sugerir.
- Se o mês está em andamento (inProgress), deixe claro o que é previsto e o que já foi realizado.
- Não dê conselho de investimento.`;

const money = (cents: number) =>
  (cents / 100).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Texto do usuário para a IA: os números já formatados, para ela não precisar converter centavos. */
export function buildSummaryPrompt(input: SummaryInput): string {
  const m = (c: number) => money(c);
  const lines: string[] = [
    `Mês resumido: ${input.month.slice(0, 7)} (hoje é ${input.today}; ${input.inProgress ? 'mês em andamento' : 'mês encerrado'})`,
    `Receitas: previstas ${m(input.income.projected)}, realizadas ${m(input.income.realized)}; mês anterior ${m(input.income.previousMonth)}`,
    `Despesas: previstas ${m(input.expense.projected)}, realizadas ${m(input.expense.realized)}; mês anterior ${m(input.expense.previousMonth)}; média dos 3 meses anteriores ${m(input.expense.averageLast3)}`,
    `Saldo das contas no fim do mês: ${m(input.balanceMonthEnd)}`,
  ];
  if (input.topExpenses.length) {
    lines.push('Maiores categorias de despesa (no mês | mês anterior | média 3 meses):');
    for (const c of input.topExpenses) lines.push(`- ${c.name}: ${m(c.total)} | ${m(c.previous)} | ${m(c.average)}`);
  }
  if (input.budgets.length) {
    lines.push('Orçamentos (orçado | gasto | situação [ok, pace = acima do ritmo, warning = 80%+, over = estourou]):');
    for (const b of input.budgets) lines.push(`- ${b.name}: ${m(b.budget)} | ${m(b.spent)} | ${b.status}`);
  }
  if (input.unbudgeted.length) {
    lines.push('Despesas sem orçamento:');
    for (const u of input.unbudgeted) lines.push(`- ${u.name}: ${m(u.total)}`);
  }
  if (input.invoicesDue.length) {
    lines.push('Faturas que vencem no mês:');
    for (const i of input.invoicesDue) lines.push(`- ${i.cardName}: ${m(i.total)} em ${i.dueDate} (${i.status})`);
  }
  if (input.commitments.length) {
    lines.push('Compromissos já assumidos (parcelas + fixos) por mês:');
    for (const c of input.commitments) {
      lines.push(`- ${c.month.slice(0, 7)}: parcelas ${m(c.installments)}, fixos ${m(c.fixed)}`);
    }
  }
  return lines.join('\n');
}

const text = (v: unknown, max: number): string | null =>
  typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null;

const list = (v: unknown, max: number, size: number): string[] =>
  Array.isArray(v) ? v.map((x) => text(x, size)).filter((x): x is string => !!x).slice(0, max) : [];

/** Valida a resposta da IA; sem a frase principal, a resposta não serve. */
export function parseSummary(raw: unknown): MonthSummary | null {
  if (!raw || typeof raw !== 'object') return null;
  const r = raw as Record<string, unknown>;
  const headline = text(r.headline, 200);
  if (!headline) return null;
  return {
    headline,
    highlights: list(r.highlights, 5, 300),
    attention: list(r.attention, 4, 300),
    tip: text(r.tip, 300),
  };
}
