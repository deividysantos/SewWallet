import { z } from 'zod';
import { prisma } from '../db';
import { addDays, fromDate, maxDate, toDate, today as todayFn, type DateStr } from '../lib/dates';
import { dateStr, HttpError, id, notFound } from '../lib/http';
import { getItem, listAccounts, listTransactions, pluggyConfigured, PluggyError } from '../lib/pluggy';
import { ownedAccount, ownedCard } from './owned';
import { ingestOpenFinance } from './suggestions';

/** Quantos dias antes da última leitura buscar de novo (transações que o banco lança com atraso). */
const OVERLAP_DAYS = 7;

function requireConfigured() {
  if (!pluggyConfigured()) {
    throw new HttpError(400, 'Open Finance não configurado no servidor (PLUGGY_CLIENT_ID e PLUGGY_CLIENT_SECRET)');
  }
}

const pluggyFail = (e: unknown) =>
  e instanceof PluggyError ? new HttpError(502, e.message) : e instanceof Error ? e : new Error(String(e));

async function ownedItem(userId: string, id: string) {
  const item = await prisma.openFinanceItem.findFirst({ where: { id, userId } });
  if (!item) throw notFound('Conexão');
  return item;
}

export async function listItems(userId: string) {
  const items = await prisma.openFinanceItem.findMany({
    where: { userId },
    include: { accounts: { orderBy: [{ type: 'asc' }, { name: 'asc' }] } },
    orderBy: { createdAt: 'asc' },
  });
  return items.map((i) => ({
    id: i.id,
    itemId: i.itemId,
    name: i.name,
    status: i.status,
    lastSyncAt: i.lastSyncAt?.toISOString() ?? null,
    lastError: i.lastError,
    accounts: i.accounts.map((a) => ({
      id: a.id,
      pluggyId: a.pluggyId,
      type: a.type,
      name: a.name,
      number: a.number,
      accountId: a.accountId,
      cardId: a.cardId,
      syncFrom: fromDate(a.syncFrom),
      lastSyncAt: a.lastSyncAt?.toISOString() ?? null,
    })),
  }));
}

export const addItemSchema = z.object({
  /** Id do item na Pluggy (painel da Pluggy, conector Meu Pluggy, ou o onSuccess do Pluggy Connect). */
  itemId: z.string().trim().min(8).max(100),
  /** Transações a partir deste dia viram sugestão. Padrão: 7 dias atrás. */
  syncFrom: dateStr.optional(),
});

/** Cadastra a conexão: lê o banco e as contas/cartões na Pluggy (ainda sem ligar a nada no app). */
export async function addItem(userId: string, input: z.infer<typeof addItemSchema>, today: DateStr) {
  requireConfigured();
  const exists = await prisma.openFinanceItem.findFirst({ where: { userId, itemId: input.itemId } });
  if (exists) throw new HttpError(409, 'Esta conexão já está cadastrada');
  let item, accounts;
  try {
    item = await getItem(input.itemId);
    accounts = await listAccounts(input.itemId);
  } catch (e) {
    throw pluggyFail(e);
  }
  const created = await prisma.openFinanceItem.create({
    data: { userId, itemId: input.itemId, name: item.connector?.name ?? 'Banco', status: item.status ?? null },
  });
  await upsertAccounts(created.id, accounts, input.syncFrom ?? addDays(today, -7));
  return created;
}

async function upsertAccounts(itemDbId: string, accounts: Awaited<ReturnType<typeof listAccounts>>, syncFrom: DateStr) {
  for (const a of accounts) {
    const data = {
      type: a.type === 'CREDIT' ? 'CREDIT' : 'BANK',
      name: (a.marketingName || a.name || 'Conta').slice(0, 200),
      number: a.number ?? null,
    };
    await prisma.openFinanceAccount.upsert({
      where: { pluggyId: a.id },
      create: { ...data, itemId: itemDbId, pluggyId: a.id, syncFrom: toDate(syncFrom) },
      update: data,
    });
  }
}

/** Lê de novo as contas/cartões do item (o banco pode ter liberado uma conta nova). */
export async function refreshItemAccounts(userId: string, id: string, today: DateStr) {
  requireConfigured();
  const item = await ownedItem(userId, id);
  try {
    const [info, accounts] = await Promise.all([getItem(item.itemId), listAccounts(item.itemId)]);
    await prisma.openFinanceItem.update({
      where: { id: item.id },
      data: { name: info.connector?.name ?? item.name, status: info.status ?? null },
    });
    await upsertAccounts(item.id, accounts, addDays(today, -7));
  } catch (e) {
    throw pluggyFail(e);
  }
}

export async function deleteItem(userId: string, id: string) {
  const item = await ownedItem(userId, id);
  await prisma.openFinanceItem.delete({ where: { id: item.id } });
}

export const linkAccountSchema = z
  .object({
    /** Conta OU cartão do app; os dois null: deixa de sincronizar. */
    accountId: id.nullish(),
    cardId: id.nullish(),
    syncFrom: dateStr.optional(),
  })
  .refine((v) => !(v.accountId && v.cardId), { message: 'Informe uma conta OU um cartão' });

/** Liga uma conta/cartão da Pluggy a uma conta/cartão do app. */
export async function linkAccount(userId: string, id: string, input: z.infer<typeof linkAccountSchema>) {
  const acc = await prisma.openFinanceAccount.findFirst({ where: { id, item: { userId } } });
  if (!acc) throw notFound('Conta do Open Finance');
  if (input.accountId) {
    if (acc.type === 'CREDIT') throw new HttpError(400, 'Cartão de crédito do banco: ligue a um cartão do app');
    await ownedAccount(userId, input.accountId);
  }
  if (input.cardId) {
    if (acc.type !== 'CREDIT') throw new HttpError(400, 'Conta do banco: ligue a uma conta do app');
    await ownedCard(userId, input.cardId);
  }
  return prisma.openFinanceAccount.update({
    where: { id: acc.id },
    data: {
      ...(input.accountId !== undefined || input.cardId !== undefined
        ? { accountId: input.accountId ?? null, cardId: input.cardId ?? null }
        : {}),
      ...(input.syncFrom ? { syncFrom: toDate(input.syncFrom), lastSyncAt: null } : {}),
    },
  });
}

export interface SyncResult {
  /** Transações novas que viraram sugestão (ou foram ignoradas por não serem movimentação). */
  created: number;
  /** Já tinham chegado antes. */
  skipped: number;
  errors: string[];
}

const running = new Set<string>();

/**
 * Lê as transações novas das contas ligadas e manda cada uma para o processamento (IA de vínculo
 * e categorização). Só transações confirmadas pelo banco (POSTED) e a partir de `syncFrom`.
 */
export async function syncItem(itemDbId: string, today: DateStr = todayFn()): Promise<SyncResult> {
  const result: SyncResult = { created: 0, skipped: 0, errors: [] };
  if (running.has(itemDbId)) return result;
  running.add(itemDbId);
  try {
    const item = await prisma.openFinanceItem.findUniqueOrThrow({ where: { id: itemDbId }, include: { accounts: true } });
    try {
      const info = await getItem(item.itemId);
      await prisma.openFinanceItem.update({
        where: { id: item.id },
        data: { status: info.status ?? null, name: info.connector?.name ?? item.name },
      });
    } catch (e) {
      result.errors.push((e as Error).message);
    }
    for (const acc of item.accounts) {
      if (!acc.accountId && !acc.cardId) continue;
      const syncFrom = fromDate(acc.syncFrom);
      const from = acc.lastSyncAt ? maxDate(syncFrom, addDays(fromDate(acc.lastSyncAt), -OVERLAP_DAYS)) : syncFrom;
      try {
        const txs = await listTransactions(acc.pluggyId, from);
        // Mais antigas primeiro: a ordem em que aconteceram.
        txs.sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
        for (const t of txs) {
          if (t.status && t.status !== 'POSTED') continue;
          if (t.date.slice(0, 10) < syncFrom) continue;
          const r = await ingestOpenFinance(item.userId, { id: acc.id, name: acc.name, bankName: item.name }, t, today);
          if (r.created) result.created++;
          else result.skipped++;
        }
        await prisma.openFinanceAccount.update({ where: { id: acc.id }, data: { lastSyncAt: new Date() } });
      } catch (e) {
        result.errors.push(`${acc.name}: ${(e as Error).message}`);
      }
    }
    await prisma.openFinanceItem.update({
      where: { id: item.id },
      data: { lastSyncAt: new Date(), lastError: result.errors.length ? result.errors.join(' | ').slice(0, 1000) : null },
    });
    return result;
  } finally {
    running.delete(itemDbId);
  }
}

/** Sincroniza todas as conexões do usuário. */
export async function syncUser(userId: string, today: DateStr): Promise<SyncResult> {
  requireConfigured();
  const items = await prisma.openFinanceItem.findMany({ where: { userId }, select: { id: true } });
  const total: SyncResult = { created: 0, skipped: 0, errors: [] };
  for (const i of items) {
    const r = await syncItem(i.id, today);
    total.created += r.created;
    total.skipped += r.skipped;
    total.errors.push(...r.errors);
  }
  return total;
}

/**
 * Sincronização periódica de todas as conexões (a API fica atrás do Tailscale: a Pluggy não
 * alcança um webhook, então o servidor pergunta). Intervalo em OPEN_FINANCE_SYNC_MINUTES (padrão 60).
 */
export function startOpenFinanceScheduler(): (() => void) | null {
  if (!pluggyConfigured()) return null;
  const minutes = Math.max(15, Number(process.env.OPEN_FINANCE_SYNC_MINUTES ?? 60) || 60);
  const run = async () => {
    const items = await prisma.openFinanceItem.findMany({ select: { id: true } });
    for (const i of items) {
      try {
        const r = await syncItem(i.id);
        if (r.created || r.errors.length) {
          console.log(`Open Finance: ${r.created} novas, ${r.errors.length} erros`, r.errors.join(' | '));
        }
      } catch (e) {
        console.error('Open Finance: falha ao sincronizar', e);
      }
    }
  };
  const first = setTimeout(() => void run(), 60_000);
  const timer = setInterval(() => void run(), minutes * 60_000);
  console.log(`Open Finance: sincronizando a cada ${minutes} min`);
  return () => {
    clearTimeout(first);
    clearInterval(timer);
  };
}
