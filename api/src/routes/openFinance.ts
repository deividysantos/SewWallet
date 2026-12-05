import { Router } from 'express';
import { today } from '../lib/dates';
import { parse } from '../lib/http';
import { pluggyConfigured } from '../lib/pluggy';
import {
  addItem,
  addItemSchema,
  deleteItem,
  linkAccount,
  linkAccountSchema,
  listItems,
  refreshItemAccounts,
  syncUser,
} from '../services/openFinance';

/** Open Finance (Pluggy): conexões dos bancos, ligação das contas e sincronização. */
export const openFinanceRouter = Router();

openFinanceRouter.get('/', async (req, res) => {
  res.json({ configured: pluggyConfigured(), items: await listItems(req.userId) });
});

openFinanceRouter.post('/items', async (req, res) => {
  const body = parse(addItemSchema, req.body);
  await addItem(req.userId, body, today());
  res.status(201).json({ configured: true, items: await listItems(req.userId) });
});

openFinanceRouter.post('/items/:id/refresh', async (req, res) => {
  await refreshItemAccounts(req.userId, req.params.id, today());
  res.json({ configured: true, items: await listItems(req.userId) });
});

openFinanceRouter.delete('/items/:id', async (req, res) => {
  await deleteItem(req.userId, req.params.id);
  res.status(204).end();
});

openFinanceRouter.patch('/accounts/:id', async (req, res) => {
  const body = parse(linkAccountSchema, req.body);
  await linkAccount(req.userId, req.params.id, body);
  res.json({ configured: pluggyConfigured(), items: await listItems(req.userId) });
});

/** Busca agora as transações novas (além da sincronização periódica). */
openFinanceRouter.post('/sync', async (req, res) => {
  res.json(await syncUser(req.userId, today()));
});
