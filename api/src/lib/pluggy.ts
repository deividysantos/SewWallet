import type { PluggyTransaction } from '../domain/openFinance';

/**
 * Cliente da API da Pluggy (Open Finance). Credenciais em PLUGGY_CLIENT_ID / PLUGGY_CLIENT_SECRET
 * (painel da Pluggy). A chave de acesso vale 2 horas e é renovada sozinha.
 */

export class PluggyError extends Error {
  constructor(
    message: string,
    public status?: number,
  ) {
    super(message);
  }
}

export function pluggyConfigured(): boolean {
  return !!process.env.PLUGGY_CLIENT_ID && !!process.env.PLUGGY_CLIENT_SECRET;
}

const base = () => (process.env.PLUGGY_BASE_URL || 'https://api.pluggy.ai').replace(/\/$/, '');

let cached: { key: string; expires: number } | null = null;

async function apiKey(force = false): Promise<string> {
  if (!force && cached && cached.expires > Date.now()) return cached.key;
  const clientId = process.env.PLUGGY_CLIENT_ID;
  const clientSecret = process.env.PLUGGY_CLIENT_SECRET;
  if (!clientId || !clientSecret) throw new PluggyError('Pluggy não configurada (PLUGGY_CLIENT_ID e PLUGGY_CLIENT_SECRET no .env)');
  const res = await call('POST', '/auth', { clientId, clientSecret }, null);
  const key = (res as { apiKey?: string }).apiKey;
  if (!key) throw new PluggyError('A Pluggy não devolveu a chave de acesso');
  // Vale 2 horas; renova com folga.
  cached = { key, expires: Date.now() + 100 * 60_000 };
  return key;
}

async function call(method: string, path: string, body: unknown, key: string | null): Promise<unknown> {
  let res: Response;
  try {
    res = await fetch(`${base()}${path}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json',
        ...(key ? { 'X-API-KEY': key } : {}),
      },
      body: body == null ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(30_000),
    });
  } catch (e) {
    throw new PluggyError(`Não foi possível falar com a Pluggy: ${(e as Error).message}`);
  }
  const text = await res.text().catch(() => '');
  if (!res.ok) {
    let message = text.slice(0, 200);
    try {
      const j = JSON.parse(text) as { message?: string; codeDescription?: string };
      message = [j.codeDescription, j.message].filter(Boolean).join(': ') || message;
    } catch {
      /* corpo não é JSON */
    }
    throw new PluggyError(`A Pluggy respondeu ${res.status}: ${message}`, res.status);
  }
  return text ? JSON.parse(text) : null;
}

/** Chamada autenticada; com 401 (chave vencida) renova a chave e tenta uma vez mais. */
async function authed(method: string, path: string, body: unknown = null): Promise<unknown> {
  try {
    return await call(method, path, body, await apiKey());
  } catch (e) {
    if (e instanceof PluggyError && e.status === 401) return call(method, path, body, await apiKey(true));
    throw e;
  }
}

export interface PluggyItem {
  id: string;
  status?: string | null;
  executionStatus?: string | null;
  lastUpdatedAt?: string | null;
  connector?: { name?: string | null } | null;
  error?: { message?: string | null } | null;
}

export interface PluggyAccount {
  id: string;
  type: 'BANK' | 'CREDIT' | string;
  subtype?: string | null;
  name: string;
  marketingName?: string | null;
  number?: string | null;
}

export const getItem = (itemId: string) => authed('GET', `/items/${encodeURIComponent(itemId)}`) as Promise<PluggyItem>;

export async function listAccounts(itemId: string): Promise<PluggyAccount[]> {
  const out: PluggyAccount[] = [];
  for (let page = 1; ; page++) {
    const r = (await authed('GET', `/accounts?itemId=${encodeURIComponent(itemId)}&pageSize=500&page=${page}`)) as {
      results?: PluggyAccount[];
      totalPages?: number;
    };
    out.push(...(r.results ?? []));
    if (!r.totalPages || page >= r.totalPages) return out;
  }
}

/** Investimento como a Pluggy entrega (valores em reais, datas ISO). Cada instituição preenche o que tem. */
export interface PluggyInvestment {
  id: string;
  name?: string | null;
  code?: string | null;
  type?: string | null;
  subtype?: string | null;
  issuer?: string | null;
  quantity?: number | null;
  /** Preço unitário (ou da cota) na data de referência. */
  value?: number | null;
  /** Valor bruto atual. */
  amount?: number | null;
  /** Saldo líquido. */
  balance?: number | null;
  /** Valor investido. */
  amountOriginal?: number | null;
  amountWithdrawal?: number | null;
  date?: string | null;
  dueDate?: string | null;
  rate?: number | null;
  rateType?: string | null;
  fixedAnnualRate?: number | null;
  status?: string | null;
}

/** Movimentação de um investimento (compra, venda, resgate...). */
export interface PluggyInvestmentTransaction {
  id?: string;
  type?: string | null;
  movementType?: string | null;
  description?: string | null;
  quantity?: number | null;
  value?: number | null;
  amount?: number | null;
  date?: string | null;
  tradeDate?: string | null;
}

/** Investimentos do item (todas as páginas). */
export async function listInvestments(itemId: string): Promise<PluggyInvestment[]> {
  const out: PluggyInvestment[] = [];
  for (let page = 1; page <= 20; page++) {
    const r = (await authed('GET', `/investments?itemId=${encodeURIComponent(itemId)}&pageSize=500&page=${page}`)) as {
      results?: PluggyInvestment[];
      totalPages?: number;
    };
    out.push(...(r.results ?? []));
    if (!r.totalPages || page >= r.totalPages) break;
  }
  return out;
}

/** Movimentações de um investimento (as mais recentes primeiro, até 500). */
export async function listInvestmentTransactions(investmentId: string): Promise<PluggyInvestmentTransaction[]> {
  const r = (await authed('GET', `/investments/${encodeURIComponent(investmentId)}/transactions?pageSize=500`)) as {
    results?: PluggyInvestmentTransaction[];
  };
  return r.results ?? [];
}

/** Transações da conta a partir de `dateFrom` (AAAA-MM-DD), todas as páginas (cursor). */
export async function listTransactions(accountId: string, dateFrom: string): Promise<PluggyTransaction[]> {
  const out: PluggyTransaction[] = [];
  const first = `/v2/transactions?accountId=${encodeURIComponent(accountId)}&dateFrom=${dateFrom}`;
  let path: string | null = first;
  for (let i = 0; path && i < 100; i++) {
    const r = (await authed('GET', path)) as { results?: PluggyTransaction[]; next?: string | null };
    out.push(...(r.results ?? []));
    path = r.next ? nextPath(r.next, first) : null;
  }
  return out;
}

/** `next` vem pronto para anexar ao caminho ("?...&after=..."); se vier só o cursor, monta. */
function nextPath(next: string, first: string): string {
  if (next.startsWith('?')) return `/v2/transactions${next}`;
  if (next.startsWith('/')) return next;
  return `${first}&after=${encodeURIComponent(next)}`;
}
