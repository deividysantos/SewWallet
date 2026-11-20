import { prisma, type Db } from '../db';
import { notFound } from '../lib/http';

// Garante que o registro pertence ao usuário logado.

export async function ownedAccount(userId: string, id: string, db: Db = prisma) {
  const row = await db.account.findFirst({ where: { id, userId } });
  if (!row) throw notFound('Conta');
  return row;
}

export async function ownedCard(userId: string, id: string, db: Db = prisma) {
  const row = await db.creditCard.findFirst({ where: { id, userId } });
  if (!row) throw notFound('Cartão');
  return row;
}

export async function ownedCategory(userId: string, id: string, db: Db = prisma) {
  const row = await db.category.findFirst({ where: { id, userId } });
  if (!row) throw notFound('Categoria');
  return row;
}

export async function ownedTransaction(userId: string, id: string, db: Db = prisma) {
  const row = await db.transaction.findFirst({ where: { id, userId } });
  if (!row) throw notFound('Lançamento');
  return row;
}

export async function ownedTag(userId: string, id: string, db: Db = prisma) {
  const row = await db.tag.findFirst({ where: { id, userId } });
  if (!row) throw notFound('Tag');
  return row;
}

/** Confere que todas as tags são do usuário; devolve os ids sem repetição. */
export async function ownedTagIds(userId: string, ids: string[], db: Db = prisma): Promise<string[]> {
  const unique = [...new Set(ids)];
  if (unique.length === 0) return [];
  const count = await db.tag.count({ where: { userId, id: { in: unique } } });
  if (count !== unique.length) throw notFound('Tag');
  return unique;
}

export async function ownedInvoice(userId: string, id: string, db: Db = prisma) {
  const row = await db.invoice.findFirst({ where: { id, card: { userId } }, include: { card: true } });
  if (!row) throw notFound('Fatura');
  return row;
}
