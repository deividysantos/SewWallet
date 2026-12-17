import type { Investment } from '@prisma/client';
import { prisma } from '../db';
import {
  currentValue,
  groupOf,
  isClosedStatus,
  isoDay,
  normalizeInvestment,
  rateLabel,
  summarize,
  cents,
} from '../domain/investments';
import { fromDate, toDate } from '../lib/dates';
import { HttpError, notFound } from '../lib/http';
import {
  listInvestments,
  listInvestmentTransactions,
  pluggyConfigured,
  PluggyError,
  type PluggyInvestmentTransaction,
} from '../lib/pluggy';

const pluggyFail = (e: unknown) =>
  e instanceof PluggyError ? new HttpError(502, e.message) : e instanceof Error ? e : new Error(String(e));

export interface InvestmentSyncResult {
  /** Posições lidas agora. */
  count: number;
  errors: string[];
}

const running = new Set<string>();

/** Lê as posições do item na Pluggy: atualiza as que vieram e marca como encerradas as que sumiram. */
export async function syncItemInvestments(itemDbId: string): Promise<InvestmentSyncResult> {
  const result: InvestmentSyncResult = { count: 0, errors: [] };
  if (running.has(itemDbId)) return result;
  running.add(itemDbId);
  try {
    const item = await prisma.openFinanceItem.findUniqueOrThrow({ where: { id: itemDbId } });
    let list;
    try {
      list = await listInvestments(item.itemId);
    } catch (e) {
      result.errors.push((e as Error).message);
      return result;
    }
    const seen: string[] = [];
    for (const p of list) {
      const f = normalizeInvestment(p);
      const data = {
        ...f,
        refDate: f.refDate ? toDate(f.refDate) : null,
        dueDate: f.dueDate ? toDate(f.dueDate) : null,
        closed: isClosedStatus(f.status),
      };
      await prisma.investment.upsert({
        where: { pluggyId: p.id },
        create: { ...data, pluggyId: p.id, userId: item.userId, itemId: item.id },
        update: data,
      });
      seen.push(p.id);
      result.count++;
    }
    // Só marca como encerrada o que sumiu quando a Pluggy respondeu com sucesso.
    await prisma.investment.updateMany({
      where: { itemId: item.id, closed: false, pluggyId: { notIn: seen } },
      data: { closed: true },
    });
    return result;
  } finally {
    running.delete(itemDbId);
  }
}

/** Sincroniza os investimentos de todas as conexões do usuário. */
export async function syncUserInvestments(userId: string): Promise<InvestmentSyncResult> {
  if (!pluggyConfigured()) {
    throw new HttpError(400, 'Open Finance não configurado no servidor (PLUGGY_CLIENT_ID e PLUGGY_CLIENT_SECRET)');
  }
  const items = await prisma.openFinanceItem.findMany({ where: { userId }, select: { id: true } });
  const total: InvestmentSyncResult = { count: 0, errors: [] };
  for (const i of items) {
    const r = await syncItemInvestments(i.id);
    total.count += r.count;
    total.errors.push(...r.errors);
  }
  return total;
}

/** Última tentativa de primeira leitura por usuário (evita chamar a Pluggy a cada abertura da aba vazia). */
const firstTry = new Map<string, number>();
const FIRST_TRY_GAP_MS = 10 * 60_000;

const dto = (i: Investment & { item: { name: string } }) => {
  const fields = {
    rate: i.rate,
    rateType: i.rateType,
    fixedAnnualRate: i.fixedAnnualRate,
  };
  const current = currentValue(i);
  return {
    id: i.id,
    name: i.name,
    code: i.code,
    type: i.type,
    subtype: i.subtype,
    group: groupOf(i.type, i.subtype),
    issuer: i.issuer,
    institution: i.item.name,
    quantity: i.quantity,
    /** Preço unitário em centavos (com casas decimais). */
    unitValue: i.unitValue,
    current,
    amount: i.amount,
    balance: i.balance,
    invested: i.invested,
    withdrawable: i.withdrawable,
    refDate: i.refDate ? fromDate(i.refDate) : null,
    dueDate: i.dueDate ? fromDate(i.dueDate) : null,
    rateLabel: rateLabel(fields),
    status: i.status,
    updatedAt: i.updatedAt.toISOString(),
  };
};

/** Carteira: posições abertas, totais e totais por grupo. */
export async function listPortfolio(userId: string) {
  const connections = await prisma.openFinanceItem.count({ where: { userId } });
  let syncError: string | null = null;
  let existing = await prisma.investment.count({ where: { userId } });
  if (existing === 0 && connections > 0 && pluggyConfigured()) {
    const last = firstTry.get(userId) ?? 0;
    if (Date.now() - last > FIRST_TRY_GAP_MS) {
      firstTry.set(userId, Date.now());
      const r = await syncUserInvestments(userId).catch((e) => ({ count: 0, errors: [(e as Error).message] }));
      if (r.errors.length) syncError = r.errors.join(' | ').slice(0, 300);
      existing = r.count;
    }
  }

  const rows = await prisma.investment.findMany({
    where: { userId, closed: false },
    include: { item: { select: { name: true } } },
  });
  const items = rows
    .map(dto)
    .sort((a, b) => b.current - a.current || a.name.localeCompare(b.name));
  const latest = rows.reduce<Date | null>((m, r) => (!m || r.updatedAt > m ? r.updatedAt : m), null);
  return {
    configured: pluggyConfigured(),
    connections,
    summary: summarize(items.map((i) => ({ group: i.group, current: i.current, invested: i.invested }))),
    items,
    updatedAt: latest?.toISOString() ?? null,
    syncError,
  };
}

const movementDto = (t: PluggyInvestmentTransaction) => ({
  date: isoDay(t.tradeDate) ?? isoDay(t.date),
  type: t.type ?? null,
  movementType: t.movementType ?? null,
  description: t.description ?? null,
  quantity: typeof t.quantity === 'number' ? t.quantity : null,
  /** Preço unitário em centavos. */
  unitValue: typeof t.value === 'number' ? t.value * 100 : null,
  amount: cents(t.amount),
});

/** Uma posição com as movimentações (lidas na hora da Pluggy; se falhar, vem sem elas). */
export async function investmentDetail(userId: string, id: string) {
  const inv = await prisma.investment.findFirst({ where: { id, userId }, include: { item: { select: { name: true } } } });
  if (!inv) throw notFound('Investimento');
  let transactions: ReturnType<typeof movementDto>[] = [];
  let transactionsError: string | null = null;
  if (pluggyConfigured()) {
    try {
      transactions = (await listInvestmentTransactions(inv.pluggyId))
        .map(movementDto)
        .sort((a, b) => ((a.date ?? '') < (b.date ?? '') ? 1 : (a.date ?? '') > (b.date ?? '') ? -1 : 0));
    } catch (e) {
      transactionsError = pluggyFail(e).message;
    }
  }
  return { ...dto(inv), transactions, transactionsError };
}

/**
 * Leitura periódica das posições (a cada OPEN_FINANCE_SYNC_MINUTES, no mínimo 60: os valores
 * mudam pouco). Mesma lógica do Open Finance: o servidor pergunta à Pluggy.
 */
export function startInvestmentsScheduler(): (() => void) | null {
  if (!pluggyConfigured()) return null;
  const minutes = Math.max(60, Number(process.env.OPEN_FINANCE_SYNC_MINUTES ?? 60) || 60);
  const run = async () => {
    const items = await prisma.openFinanceItem.findMany({ select: { id: true } });
    for (const i of items) {
      try {
        const r = await syncItemInvestments(i.id);
        if (r.errors.length) console.log('Investimentos:', r.errors.join(' | '));
      } catch (e) {
        console.error('Investimentos: falha ao sincronizar', e);
      }
    }
  };
  const first = setTimeout(() => void run(), 90_000);
  const timer = setInterval(() => void run(), minutes * 60_000);
  return () => {
    clearTimeout(first);
    clearInterval(timer);
  };
}
