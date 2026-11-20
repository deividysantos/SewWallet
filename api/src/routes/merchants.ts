import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../db';
import { parse } from '../lib/http';
import { aliasSchema, deleteAlias, saveAlias, updateAlias } from '../services/merchants';

/** Vínculos de nome de estabelecimento (notificação/OFX → nome escolhido). */
export const merchantsRouter = Router();

merchantsRouter.get('/', async (req, res) => {
  const rows = await prisma.merchantAlias.findMany({ where: { userId: req.userId }, orderBy: { name: 'asc' } });
  res.json(rows.map(({ id, rawName, name }) => ({ id, rawName, name })));
});

merchantsRouter.post('/', async (req, res) => {
  const { alias, renamedSuggestions } = await saveAlias(req.userId, parse(aliasSchema, req.body));
  res.status(201).json({ id: alias.id, rawName: alias.rawName, name: alias.name, renamedSuggestions });
});

merchantsRouter.put('/:id', async (req, res) => {
  const { name } = parse(z.object({ name: z.string().trim().min(1).max(200) }), req.body);
  const a = await updateAlias(req.userId, req.params.id, name);
  res.json({ id: a.id, rawName: a.rawName, name: a.name });
});

merchantsRouter.delete('/:id', async (req, res) => {
  await deleteAlias(req.userId, req.params.id);
  res.status(204).end();
});
