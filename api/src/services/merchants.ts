import { z } from 'zod';
import { prisma } from '../db';
import { aliasLookup, merchantKey } from '../domain/merchants';
import { HttpError, notFound } from '../lib/http';

export const aliasSchema = z.object({
  /** Nome como chegou (notificação ou OFX). */
  rawName: z.string().trim().min(1).max(200),
  /** Nome a usar dali em diante. */
  name: z.string().trim().min(1).max(200),
});

/** Função que devolve o nome escolhido para um nome cru (ou null). */
export async function merchantAliases(userId: string) {
  const rows = await prisma.merchantAlias.findMany({ where: { userId }, select: { key: true, name: true } });
  return aliasLookup(rows);
}

/**
 * Cria (ou troca) o vínculo e já renomeia as sugestões pendentes do mesmo estabelecimento.
 * Retorna o vínculo e quantas sugestões mudaram.
 */
export async function saveAlias(userId: string, input: z.infer<typeof aliasSchema>) {
  const key = merchantKey(input.rawName);
  if (!key) throw new HttpError(400, 'Nome do estabelecimento vazio');
  const alias = await prisma.merchantAlias.upsert({
    where: { userId_key: { userId, key } },
    create: { userId, key, rawName: input.rawName, name: input.name },
    update: { name: input.name, rawName: input.rawName },
  });
  const renamed = await renamePending(userId, key, input.name);
  return { alias, renamedSuggestions: renamed };
}

export async function updateAlias(userId: string, id: string, name: string) {
  const alias = await prisma.merchantAlias.findFirst({ where: { id, userId } });
  if (!alias) throw notFound('Vínculo');
  const updated = await prisma.merchantAlias.update({ where: { id }, data: { name } });
  await renamePending(userId, alias.key, name);
  return updated;
}

export async function deleteAlias(userId: string, id: string) {
  const alias = await prisma.merchantAlias.findFirst({ where: { id, userId } });
  if (!alias) throw notFound('Vínculo');
  await prisma.merchantAlias.delete({ where: { id } });
}

async function renamePending(userId: string, key: string, name: string): Promise<number> {
  const pending = await prisma.suggestion.findMany({
    where: { userId, status: 'PENDING', merchant: { not: null } },
    select: { id: true, merchant: true },
  });
  const ids = pending.filter((s) => merchantKey(s.merchant!) === key).map((s) => s.id);
  if (ids.length === 0) return 0;
  const r = await prisma.suggestion.updateMany({ where: { id: { in: ids } }, data: { description: name } });
  return r.count;
}
