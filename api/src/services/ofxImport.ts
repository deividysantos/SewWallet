import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { prisma } from '../db';
import { invoicePeriodForRef } from '../domain/invoice';
import { matchEntries, parseOfx, type OfxEntry, type OfxStatement } from '../domain/ofx';
import { addDays, addMonths, fromDate, startOfMonth, toDate, type DateStr } from '../lib/dates';
import { HttpError, id } from '../lib/http';
import { getOrCreateInvoice } from './invoices';
import { merchantAliases } from './merchants';
import { ownedAccount, ownedCard } from './owned';

function parseFile(ofx: string): OfxStatement {
  try {
    const stmt = parseOfx(ofx);
    if (stmt.entries.length === 0) throw new Error('Nenhum lançamento encontrado no arquivo');
    return stmt;
  } catch (e) {
    throw new HttpError(400, e instanceof Error ? e.message : 'Arquivo OFX inválido');
  }
}

/** Cartão, fatura alvo (se já existir) e os itens dela, conciliados com o arquivo. */
async function load(userId: string, cardId: string, refMonth: DateStr, ofx: string) {
  const card = await ownedCard(userId, cardId);
  const ref = startOfMonth(refMonth);
  const period = invoicePeriodForRef(ref, card);
  const invoice = await prisma.invoice.findUnique({ where: { cardId_refMonth: { cardId, refMonth: toDate(ref) } } });
  const rows = invoice
    ? await prisma.transaction.findMany({
        where: { invoiceId: invoice.id, isForecast: false },
        orderBy: [{ date: 'asc' }, { createdAt: 'asc' }],
        include: { category: { select: { id: true, name: true, color: true, icon: true } } },
      })
    : [];
  const existing = rows.map((t) => ({ ...t, date: fromDate(t.date) }));
  const stmt = parseFile(ofx);
  const matches = matchEntries(stmt.entries, existing);
  return { card, ref, period, invoice, existing, stmt, matches };
}

/** Categoria usada da última vez para o mesmo nome do arquivo (ou mesma descrição). */
async function suggestCategories(userId: string, entries: OfxEntry[]) {
  const memos = [...new Set(entries.map((e) => e.memo))];
  const names = [...new Set(entries.map((e) => e.name))];
  const rows = await prisma.transaction.findMany({
    where: {
      userId,
      categoryId: { not: null },
      isForecast: false,
      OR: [{ externalName: { in: memos } }, { externalName: { in: names } }, { description: { in: names } }],
    },
    orderBy: { date: 'desc' },
    select: { type: true, categoryId: true, externalName: true, description: true },
  });
  return (e: OfxEntry): string | null => {
    const hit =
      rows.find((r) => r.type === e.type && (r.externalName === e.memo || r.externalName === e.name)) ??
      rows.find((r) => r.type === e.type && r.description === e.name);
    return hit?.categoryId ?? null;
  };
}

export async function previewOfxImport(userId: string, cardId: string, refMonth: DateStr, ofx: string) {
  const { ref, period, invoice, existing, stmt, matches } = await load(userId, cardId, refMonth, ofx);
  const [suggest, alias] = await Promise.all([suggestCategories(userId, stmt.entries), merchantAliases(userId)]);
  const matchedIds = new Set([...matches.values()].map((m) => m.item.id));

  return {
    invoice: { id: invoice?.id ?? null, ...period, refMonth: ref },
    statement: { start: stmt.start, end: stmt.end },
    entries: stmt.entries.map((e) => {
      const m = matches.get(e.index);
      return {
        ...e,
        status: e.isPayment ? 'ignored' : m ? 'matched' : 'new',
        match: m
          ? {
              id: m.item.id,
              description: m.item.description,
              date: m.item.date,
              category: m.item.category,
              reason: m.reason,
            }
          : null,
        suggestedCategoryId: m ? null : suggest(e),
        /** Nome escolhido antes para este estabelecimento (vínculo). */
        aliasName: alias(e.name),
        /** Quantos lançamentos a importação cria (parcela atual + as que faltam). */
        creates: e.isPayment || m ? 0 : e.installment ? e.installment.total - e.installment.number + 1 : 1,
      };
    }),
    /** Itens da fatura no app que não estão no arquivo. */
    notInFile: existing
      .filter((x) => !matchedIds.has(x.id))
      .map((x) => ({
        id: x.id,
        description: x.description,
        amount: x.amount,
        date: x.date,
        type: x.type,
        installmentNumber: x.installmentNumber,
        installmentTotal: x.installmentTotal,
      })),
  };
}

export const importSchema = z.object({
  ofx: z.string().min(1).max(900_000),
  /** Decisões do usuário para os lançamentos novos. Os que não vierem aqui (ou com skip) não são criados. */
  items: z
    .array(
      z.object({
        index: z.number().int().min(0),
        description: z.string().trim().min(1).max(200),
        categoryId: id.nullish(),
        skip: z.boolean().optional(),
      }),
    )
    .max(2000),
});
export type ImportInput = z.infer<typeof importSchema>;

/**
 * Importa o arquivo para a fatura: grava o id/nome do arquivo nos lançamentos conciliados
 * e cria os novos (parcela k/N cria k..N, uma em cada fatura a partir desta).
 */
export async function importOfx(userId: string, cardId: string, refMonth: DateStr, input: ImportInput) {
  const { card, ref, invoice, stmt, matches } = await load(userId, cardId, refMonth, input.ofx);
  const decisions = new Map(input.items.map((i) => [i.index, i]));

  const categoryIds = [...new Set(input.items.map((i) => i.categoryId).filter((c): c is string => !!c))];
  const categories = await prisma.category.findMany({ where: { userId, id: { in: categoryIds } } });
  const kindOf = new Map(categories.map((c) => [c.id, c.kind]));

  const toCreate: { entry: OfxEntry; description: string; categoryId: string | null }[] = [];
  for (const e of stmt.entries) {
    if (e.isPayment || matches.has(e.index)) continue;
    const d = decisions.get(e.index);
    if (!d || d.skip) continue;
    const categoryId = d.categoryId ?? null;
    if (categoryId) {
      const kind = kindOf.get(categoryId);
      if (!kind) throw new HttpError(404, 'Categoria não encontrada(o)');
      if (kind !== e.type) throw new HttpError(400, `Categoria não combina com "${d.description}"`);
    }
    toCreate.push({ entry: e, description: d.description, categoryId });
  }

  return prisma.$transaction(async (tx) => {
    let linked = 0;
    for (const [index, m] of matches) {
      const e = stmt.entries[index];
      if (m.item.externalId === e.fitId && m.item.externalName === e.memo) continue;
      await tx.transaction.update({ where: { id: m.item.id }, data: { externalId: e.fitId, externalName: e.memo } });
      linked++;
    }

    const invoiceIds = new Map<number, string>();
    const invoiceAt = async (offset: number) => {
      if (!invoiceIds.has(offset)) {
        const inv = await getOrCreateInvoice(tx, card.id, invoicePeriodForRef(addMonths(ref, offset), card));
        invoiceIds.set(offset, inv.id);
      }
      return invoiceIds.get(offset)!;
    };

    let created = 0;
    for (const { entry: e, description, categoryId } of toCreate) {
      const common = {
        userId,
        type: e.type,
        status: 'PAID' as const,
        description,
        amount: e.amount,
        categoryId,
        cardId: card.id,
        externalId: e.fitId,
        externalName: e.memo,
      };
      if (!e.installment) {
        await tx.transaction.create({ data: { ...common, date: toDate(e.date), invoiceId: await invoiceAt(0) } });
        created++;
        continue;
      }
      const groupId = randomUUID();
      for (let n = e.installment.number, i = 0; n <= e.installment.total; n++, i++) {
        await tx.transaction.create({
          data: {
            ...common,
            date: toDate(addMonths(e.date, i)),
            invoiceId: await invoiceAt(i),
            installmentGroupId: groupId,
            installmentNumber: n,
            installmentTotal: e.installment.total,
          },
        });
        created++;
      }
    }

    return { created, linked, invoiceId: invoiceIds.get(0) ?? invoice?.id ?? null };
  });
}

// ---------------------------------------------------------------------------------------------
// Extrato de conta (corrente, poupança...): mesma ideia da fatura, mas sem parcelas e
// conciliando com tudo o que mexe na conta (despesas, receitas, transferências, pagamento de fatura).

/** Folga, em dias, para casar um lançamento do app com o do extrato pelo mesmo valor. */
const ACCOUNT_NEAR_DAYS = 3;

async function loadAccount(userId: string, accountId: string, ofx: string) {
  const account = await ownedAccount(userId, accountId);
  const stmt = parseFile(ofx);
  // Extrato de conta não tem parcelas nem "pagamento recebido" para ignorar.
  const entries: OfxEntry[] = stmt.entries.map((e) => ({ ...e, installment: null, isPayment: false }));
  // Período: o declarado no arquivo (para listar o que falta nele) e as datas dos lançamentos, com folga.
  const dates = [...entries.map((e) => e.date), stmt.start, stmt.end].filter((d): d is DateStr => !!d).sort();
  const from = addDays(dates[0], -ACCOUNT_NEAR_DAYS - 2);
  const to = addDays(dates[dates.length - 1], ACCOUNT_NEAR_DAYS + 2);

  const rows = await prisma.transaction.findMany({
    where: {
      userId,
      isForecast: false,
      OR: [{ accountId }, { toAccountId: accountId }],
      date: { gte: toDate(from), lte: toDate(to) },
    },
    orderBy: [{ date: 'asc' }, { createdAt: 'asc' }],
    include: { category: { select: { id: true, name: true, color: true, icon: true } } },
  });
  // Transferência: saída na conta de origem, entrada na de destino.
  const existing = rows.map((t) => ({
    ...t,
    date: fromDate(t.date),
    type: t.type === 'TRANSFER' ? (t.accountId === accountId ? 'EXPENSE' : 'INCOME') : t.type,
    realType: t.type,
  }));
  const matches = matchEntries(entries, existing, { nearDays: ACCOUNT_NEAR_DAYS });
  return { account, stmt: { ...stmt, entries }, existing, matches };
}

export async function previewAccountOfx(userId: string, accountId: string, ofx: string) {
  const { account, stmt, existing, matches } = await loadAccount(userId, accountId, ofx);
  const [suggest, alias] = await Promise.all([suggestCategories(userId, stmt.entries), merchantAliases(userId)]);
  const matchedIds = new Set([...matches.values()].map((m) => m.item.id));
  const first = stmt.entries.map((e) => e.date).sort()[0];
  const last = stmt.entries.map((e) => e.date).sort().at(-1)!;
  const start = stmt.start ?? first;
  const end = stmt.end ?? last;

  return {
    account: { id: account.id, name: account.name },
    statement: { start, end },
    entries: stmt.entries.map((e) => {
      const m = matches.get(e.index);
      return {
        ...e,
        status: m ? 'matched' : 'new',
        match: m
          ? {
              id: m.item.id,
              description: m.item.description,
              date: m.item.date,
              category: m.item.category,
              reason: m.reason,
              /** Pendente no app: a importação dá baixa (marca como pago na data do extrato). */
              pending: m.item.status === 'PENDING',
              transfer: m.item.realType === 'TRANSFER',
            }
          : null,
        suggestedCategoryId: m ? null : suggest(e),
        /** Nome escolhido antes para este estabelecimento (vínculo). */
        aliasName: alias(e.name),
        creates: m ? 0 : 1,
      };
    }),
    /** Lançamentos da conta no período do arquivo que não estão nele. */
    notInFile: existing
      .filter((x) => !matchedIds.has(x.id) && x.date >= start && x.date <= end)
      .map((x) => ({
        id: x.id,
        description: x.description,
        amount: x.amount,
        date: x.date,
        type: x.type,
        status: x.status,
        installmentNumber: x.installmentNumber,
        installmentTotal: x.installmentTotal,
      })),
  };
}

/** Importa o extrato: dá baixa/concilia os que já existem e cria os novos (pagos, na data do extrato). */
export async function importAccountOfx(userId: string, accountId: string, input: ImportInput) {
  const { account, stmt, matches } = await loadAccount(userId, accountId, input.ofx);
  const decisions = new Map(input.items.map((i) => [i.index, i]));

  const categoryIds = [...new Set(input.items.map((i) => i.categoryId).filter((c): c is string => !!c))];
  const categories = await prisma.category.findMany({ where: { userId, id: { in: categoryIds } } });
  const kindOf = new Map(categories.map((c) => [c.id, c.kind]));

  const toCreate: { entry: OfxEntry; description: string; categoryId: string | null }[] = [];
  for (const e of stmt.entries) {
    if (matches.has(e.index)) continue;
    const d = decisions.get(e.index);
    if (!d || d.skip) continue;
    const categoryId = d.categoryId ?? null;
    if (categoryId) {
      const kind = kindOf.get(categoryId);
      if (!kind) throw new HttpError(404, 'Categoria não encontrada(o)');
      if (kind !== e.type) throw new HttpError(400, `Categoria não combina com "${d.description}"`);
    }
    toCreate.push({ entry: e, description: d.description, categoryId });
  }

  return prisma.$transaction(async (tx) => {
    let linked = 0;
    let paid = 0;
    for (const [index, m] of matches) {
      const e = stmt.entries[index];
      const markPaid = m.item.status === 'PENDING';
      // Transferência: o id do extrato fica com quem ainda não tem (a outra conta pode já ter gravado o dela).
      const setExternal =
        (m.item.realType !== 'TRANSFER' || !m.item.externalId) &&
        (m.item.externalId !== e.fitId || m.item.externalName !== e.memo);
      if (!markPaid && !setExternal) continue;
      await tx.transaction.update({
        where: { id: m.item.id },
        data: {
          ...(setExternal ? { externalId: e.fitId, externalName: e.memo } : {}),
          ...(markPaid ? { status: 'PAID' as const, paidAt: toDate(e.date) } : {}),
        },
      });
      if (markPaid) paid++;
      else linked++;
    }

    let created = 0;
    for (const { entry: e, description, categoryId } of toCreate) {
      await tx.transaction.create({
        data: {
          userId,
          type: e.type,
          status: 'PAID',
          description,
          amount: e.amount,
          date: toDate(e.date),
          paidAt: toDate(e.date),
          categoryId,
          accountId: account.id,
          externalId: e.fitId,
          externalName: e.memo,
        },
      });
      created++;
    }
    return { created, linked, paid };
  });
}
