import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../db';
import { HttpError, parse } from '../lib/http';
import { ownedTag } from '../services/owned';

export const tagsRouter = Router();

const tagSchema = z.object({
  name: z.string().trim().min(1).max(40),
  color: z.string().max(20).nullish(),
});

/** Tags com quantos lançamentos usam cada uma. */
tagsRouter.get('/', async (req, res) => {
  const rows = await prisma.tag.findMany({
    where: { userId: req.userId },
    orderBy: { name: 'asc' },
    include: { _count: { select: { transactions: true } } },
  });
  res.json(rows.map(({ _count, ...t }) => ({ ...t, count: _count.transactions })));
});

async function checkUnique(userId: string, name: string, exceptId?: string) {
  const other = await prisma.tag.findFirst({
    where: { userId, name: { equals: name, mode: 'insensitive' }, NOT: exceptId ? { id: exceptId } : undefined },
  });
  if (other) throw new HttpError(409, `Já existe a tag "${other.name}"`);
}

tagsRouter.post('/', async (req, res) => {
  const body = parse(tagSchema, req.body);
  await checkUnique(req.userId, body.name);
  res.status(201).json(await prisma.tag.create({ data: { ...body, userId: req.userId } }));
});

tagsRouter.put('/:id', async (req, res) => {
  await ownedTag(req.userId, req.params.id);
  const body = parse(tagSchema.partial(), req.body);
  if (body.name) await checkUnique(req.userId, body.name, req.params.id);
  res.json(await prisma.tag.update({ where: { id: req.params.id }, data: body }));
});

/** Os lançamentos continuam, só perdem a tag. */
tagsRouter.delete('/:id', async (req, res) => {
  await ownedTag(req.userId, req.params.id);
  await prisma.tag.delete({ where: { id: req.params.id } });
  res.status(204).end();
});
