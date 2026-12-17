import { Router } from 'express';
import { id, parse } from '../lib/http';
import { investmentDetail, listPortfolio, syncUserInvestments } from '../services/investments';
import { z } from 'zod';

/**
 * Investimentos lidos pela Pluggy (Open Finance): só leitura. O app mostra o que o banco ou a
 * corretora informa; valores em centavos.
 */
export const investmentsRouter = Router();

investmentsRouter.get('/', async (req, res) => {
  res.json(await listPortfolio(req.userId));
});

/** Lê de novo as posições na Pluggy e devolve a carteira atualizada. */
investmentsRouter.post('/sync', async (req, res) => {
  const result = await syncUserInvestments(req.userId);
  res.json({ ...(await listPortfolio(req.userId)), syncError: result.errors.length ? result.errors.join(' | ').slice(0, 300) : null });
});

investmentsRouter.get('/:id', async (req, res) => {
  const { id: invId } = parse(z.object({ id }), req.params);
  res.json(await investmentDetail(req.userId, invId));
});
