import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../db';
import { HttpError, money, parse } from '../lib/http';
import { ownedCategory } from '../services/owned';

export const budgetsRouter = Router();

/** Orçamentos mensais por categoria de despesa. */
budgetsRouter.get('/', async (req, res) => {
  res.json(
    await prisma.budget.findMany({
      where: { userId: req.userId },
      select: { categoryId: true, amount: true, updatedAt: true },
    }),
  );
});

/** Cria ou troca o orçamento mensal da categoria. */
budgetsRouter.put('/:categoryId', async (req, res) => {
  const { amount } = parse(z.object({ amount: money }), req.body);
  const category = await ownedCategory(req.userId, req.params.categoryId);
  if (category.kind !== 'EXPENSE') throw new HttpError(400, 'Orçamento só para categorias de despesa');
  res.json(
    await prisma.budget.upsert({
      where: { categoryId: category.id },
      create: { userId: req.userId, categoryId: category.id, amount },
      update: { amount },
      select: { categoryId: true, amount: true, updatedAt: true },
    }),
  );
});

budgetsRouter.delete('/:categoryId', async (req, res) => {
  await ownedCategory(req.userId, req.params.categoryId);
  await prisma.budget.deleteMany({ where: { userId: req.userId, categoryId: req.params.categoryId } });
  res.status(204).end();
});
