import type { PluggyInvestment } from '../lib/pluggy';

/** Grupos mostrados na aba de investimentos. */
export type InvestmentGroup = 'FIXED_INCOME' | 'TREASURY' | 'STOCK' | 'FII' | 'ETF' | 'FUND' | 'PENSION' | 'COE' | 'OTHER';

export const GROUP_LABELS: Record<InvestmentGroup, string> = {
  FIXED_INCOME: 'Renda fixa',
  TREASURY: 'Tesouro Direto',
  STOCK: 'Ações e BDRs',
  FII: 'Fundos imobiliários',
  ETF: 'ETFs',
  FUND: 'Fundos',
  PENSION: 'Previdência',
  COE: 'COE',
  OTHER: 'Outros',
};

/** Ordem em que os grupos aparecem quando o valor empata. */
const GROUP_ORDER = Object.keys(GROUP_LABELS) as InvestmentGroup[];

export function groupOf(type: string | null | undefined, subtype: string | null | undefined): InvestmentGroup {
  switch (type) {
    case 'FIXED_INCOME':
      return subtype === 'TREASURY' ? 'TREASURY' : 'FIXED_INCOME';
    case 'EQUITY':
      if (subtype === 'REAL_ESTATE_FUND') return 'FII';
      if (subtype === 'STOCK' || subtype === 'BDR') return 'STOCK';
      return 'OTHER';
    case 'ETF':
      return 'ETF';
    case 'MUTUAL_FUND':
      return 'FUND';
    case 'SECURITY':
      return 'PENSION';
    case 'COE':
      return 'COE';
    default:
      return 'OTHER';
  }
}

/** Reais (com centavos) da Pluggy para centavos; vazio ou inválido vira null. */
export function cents(v: number | null | undefined): number | null {
  return typeof v === 'number' && Number.isFinite(v) ? Math.round(v * 100) : null;
}

const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/** Data AAAA-MM-DD de uma data ISO da Pluggy. */
export function isoDay(v: string | null | undefined): string | null {
  const m = typeof v === 'string' ? /^(\d{4}-\d{2}-\d{2})/.exec(v) : null;
  return m ? m[1]! : null;
}

/** Campos gravados de uma posição (valores em centavos). */
export interface InvestmentFields {
  name: string;
  code: string | null;
  type: string;
  subtype: string | null;
  issuer: string | null;
  quantity: number | null;
  /** Preço unitário em centavos (pode ter casas decimais: cota de fundo). */
  unitValue: number | null;
  amount: number | null;
  balance: number | null;
  invested: number | null;
  withdrawable: number | null;
  refDate: string | null;
  dueDate: string | null;
  rate: number | null;
  rateType: string | null;
  fixedAnnualRate: number | null;
  status: string | null;
}

export function normalizeInvestment(p: PluggyInvestment): InvestmentFields {
  const text = (v: string | null | undefined, max: number) => (v && v.trim() ? v.trim().slice(0, max) : null);
  return {
    name: text(p.name, 200) ?? text(p.code, 50) ?? 'Investimento',
    code: text(p.code, 50),
    type: text(p.type, 40) ?? 'OTHER',
    subtype: text(p.subtype, 40),
    issuer: text(p.issuer, 200),
    quantity: num(p.quantity),
    unitValue: num(p.value) === null ? null : num(p.value)! * 100,
    amount: cents(p.amount),
    balance: cents(p.balance),
    invested: cents(p.amountOriginal),
    withdrawable: cents(p.amountWithdrawal),
    refDate: isoDay(p.date),
    dueDate: isoDay(p.dueDate),
    rate: num(p.rate),
    rateType: text(p.rateType, 20),
    fixedAnnualRate: num(p.fixedAnnualRate),
    status: text(p.status, 30),
  };
}

const pct = (n: number) => `${n.toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`;

/** Remuneração contratada em texto: "110% do CDI", "IPCA + 6% a.a.", "12% a.a.". Sem dados: null. */
export function rateLabel(f: Pick<InvestmentFields, 'rate' | 'rateType' | 'fixedAnnualRate'>): string | null {
  const index = f.rateType;
  if (index === 'IPCA' || index === 'IGPM') {
    const spread = f.fixedAnnualRate ?? f.rate;
    return spread !== null ? `${index} + ${pct(spread)} a.a.` : index;
  }
  if (index && f.rate !== null) {
    return f.fixedAnnualRate !== null ? `${index} + ${pct(f.fixedAnnualRate)} a.a.` : `${pct(f.rate)} do ${index}`;
  }
  if (f.fixedAnnualRate !== null) return `${pct(f.fixedAnnualRate)} a.a.`;
  return null;
}

/** Posição encerrada: resgatada por completo. */
export function isClosedStatus(status: string | null | undefined): boolean {
  return status === 'TOTAL_WITHDRAWAL';
}

/** Valor atual da posição: o bruto, senão o saldo, senão quantidade × preço. */
export function currentValue(f: Pick<InvestmentFields, 'amount' | 'balance' | 'quantity' | 'unitValue'>): number {
  if (f.amount !== null) return f.amount;
  if (f.balance !== null) return f.balance;
  if (f.quantity !== null && f.unitValue !== null) return Math.round(f.quantity * f.unitValue);
  return 0;
}

export interface GroupTotal {
  group: InvestmentGroup;
  label: string;
  /** Valor atual somado. */
  current: number;
  /** Valor investido somado (só das posições que informam). */
  invested: number;
  /** Valor atual só das posições que informam o investido (para comparar com `invested`). */
  currentWithInvested: number;
  count: number;
}

export interface PortfolioSummary {
  current: number;
  invested: number;
  currentWithInvested: number;
  count: number;
  groups: GroupTotal[];
}

/** Totais da carteira e por grupo (maior valor primeiro). */
export function summarize(
  rows: { group: InvestmentGroup; current: number; invested: number | null }[],
): PortfolioSummary {
  const by = new Map<InvestmentGroup, GroupTotal>();
  for (const r of rows) {
    const g =
      by.get(r.group) ??
      ({ group: r.group, label: GROUP_LABELS[r.group], current: 0, invested: 0, currentWithInvested: 0, count: 0 } as GroupTotal);
    g.current += r.current;
    g.count += 1;
    if (r.invested !== null) {
      g.invested += r.invested;
      g.currentWithInvested += r.current;
    }
    by.set(r.group, g);
  }
  const groups = [...by.values()].sort(
    (a, b) => b.current - a.current || GROUP_ORDER.indexOf(a.group) - GROUP_ORDER.indexOf(b.group),
  );
  return {
    current: groups.reduce((s, g) => s + g.current, 0),
    invested: groups.reduce((s, g) => s + g.invested, 0),
    currentWithInvested: groups.reduce((s, g) => s + g.currentWithInvested, 0),
    count: rows.length,
    groups,
  };
}
