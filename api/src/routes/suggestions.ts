import type { Prisma, Suggestion } from '@prisma/client';
import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../db';
import { aiConfigured } from '../lib/ai';
import { addDays, fromDate, today, toDate } from '../lib/dates';
import { id, parse } from '../lib/http';
import {
  acceptSuggestion,
  confirmSchema,
  confirmSuggestion,
  dismissSuggestion,
  ingestNotification,
  notificationSchema,
  ownedSuggestion,
  processSuggestion,
  undoSuggestion,
  unlinkSuggestion,
} from '../services/suggestions';
import { refLabel } from '../services/invoices';

/**
 * Sugestões de lançamento: notificações dos bancos (lidas no celular) e transações do Open
 * Finance. A IA vincula ao lançamento futuro, quando existe; o usuário sempre aprova.
 */
export const suggestionsRouter = Router();

/** Resumo do que a IA vinculou (para o usuário conferir antes de aprovar). */
interface MatchDto {
  kind: string;
  id: string;
  description: string;
  amount: number;
  date: string;
  status: string | null;
  reason: string | null;
  confidence: number | null;
  /** O vinculado foi excluído/pago por fora: aprovar não funciona, só desvincular. */
  missing: boolean;
}

async function matchDtos(rows: Suggestion[]): Promise<Map<string, MatchDto>> {
  const linked = rows.filter((r) => r.matchKind && r.matchId);
  const txIds = linked.filter((r) => r.matchKind === 'TRANSACTION' || r.matchKind === 'FORECAST').map((r) => r.matchId!);
  const invIds = linked.filter((r) => r.matchKind === 'INVOICE').map((r) => r.matchId!);
  const [txs, invs] = await Promise.all([
    txIds.length
      ? prisma.transaction.findMany({
          where: { id: { in: txIds } },
          select: {
            id: true,
            description: true,
            date: true,
            amount: true,
            status: true,
            isForecast: true,
            abatements: { select: { amount: true } },
          },
        })
      : [],
    invIds.length
      ? prisma.invoice.findMany({ where: { id: { in: invIds } }, include: { card: { select: { name: true } } } })
      : [],
  ]);
  const txById = new Map(txs.map((t) => [t.id, t]));
  const invById = new Map(invs.map((i) => [i.id, i]));
  const out = new Map<string, MatchDto>();
  for (const s of linked) {
    const common = { kind: s.matchKind!, id: s.matchId!, reason: s.matchReason, confidence: s.matchConfidence };
    if (s.matchKind === 'INVOICE') {
      const inv = invById.get(s.matchId!);
      out.set(s.id, {
        ...common,
        description: inv ? `Fatura ${inv.card.name} ${refLabel(inv.refMonth)}` : 'Fatura',
        amount: 0,
        date: inv ? fromDate(inv.dueDate) : '',
        status: null,
        missing: !inv,
      });
      continue;
    }
    const t = txById.get(s.matchId!);
    const remaining = t?.isForecast ? Math.max(0, t.amount - t.abatements.reduce((a, b) => a + b.amount, 0)) : t?.amount;
    out.set(s.id, {
      ...common,
      description: t?.description ?? 'Lançamento excluído',
      amount: remaining ?? 0,
      date: t ? fromDate(t.date) : '',
      status: t ? (t.isForecast ? 'FORECAST' : t.status) : null,
      missing: !t,
    });
  }
  return out;
}

async function toDto(rows: Suggestion[]) {
  const txIds = rows.map((r) => r.transactionId).filter((x): x is string => !!x);
  const [txs, matches] = await Promise.all([
    txIds.length
      ? prisma.transaction.findMany({
          where: { id: { in: txIds } },
          select: { id: true, description: true, date: true, amount: true, status: true },
        })
      : [],
    matchDtos(rows),
  ]);
  const byId = new Map(txs.map((t) => [t.id, t]));
  return rows.map((s) => {
    const t = s.transactionId ? byId.get(s.transactionId) : undefined;
    return {
      id: s.id,
      source: s.source,
      status: s.status,
      reason: s.reason,
      app: s.app,
      appName: s.appName,
      title: s.title,
      text: s.text,
      postedAt: s.postedAt.toISOString(),
      type: s.type,
      channel: s.channel,
      amount: s.amount,
      date: s.date ? fromDate(s.date) : null,
      merchant: s.merchant,
      description: s.description,
      accountId: s.accountId,
      cardId: s.cardId,
      categoryId: s.categoryId,
      installments: s.installments,
      confidence: s.confidence,
      match: matches.get(s.id) ?? null,
      transaction: t ? { id: t.id, description: t.description, date: fromDate(t.date), amount: t.amount, status: t.status } : null,
    };
  });
}

/** O celular envia cada notificação de banco aqui. */
suggestionsRouter.post('/notifications', async (req, res) => {
  const body = parse(notificationSchema, req.body);
  const s = await ingestNotification(req.userId, body, today());
  res.status(201).json((await toDto([s]))[0]);
});

/**
 * pending: sugestões esperando aprovação (com ou sem vínculo) e as que deram erro na IA.
 * processed: aprovadas, recusadas, ignoradas ou juntadas nos últimos 30 dias.
 */
suggestionsRouter.get('/', async (req, res) => {
  const { view } = parse(z.object({ view: z.enum(['pending', 'processed']).default('pending') }), req.query);
  const where: Prisma.SuggestionWhereInput =
    view === 'pending'
      ? { userId: req.userId, status: { in: ['PENDING', 'ERROR'] } }
      : {
          userId: req.userId,
          status: { in: ['AUTO_PAID', 'ALREADY_EXISTS', 'IGNORED', 'ACCEPTED', 'DISMISSED', 'DUPLICATE'] },
          updatedAt: { gte: toDate(addDays(today(), -30)) },
        };
  const rows = await prisma.suggestion.findMany({ where, orderBy: { postedAt: 'desc' }, take: 200 });
  res.json({ aiConfigured: aiConfigured(), items: await toDto(rows) });
});

suggestionsRouter.get('/count', async (req, res) => {
  const pending = await prisma.suggestion.count({ where: { userId: req.userId, status: { in: ['PENDING', 'ERROR'] } } });
  res.json({ pending });
});

suggestionsRouter.post('/:id/accept', async (req, res) => {
  const { transactionId } = parse(z.object({ transactionId: id.nullish() }), req.body ?? {});
  res.json((await toDto([await acceptSuggestion(req.userId, req.params.id, transactionId ?? null)]))[0]);
});

/** Aprovar com um toque: baixa no vinculado, ou cria o lançamento com os dados da sugestão. */
suggestionsRouter.post('/:id/confirm', async (req, res) => {
  const body = parse(confirmSchema, req.body ?? {});
  res.json((await toDto([await confirmSuggestion(req.userId, req.params.id, body, today())]))[0]);
});

/** O vínculo da IA está errado: vira lançamento novo (categorizado). */
suggestionsRouter.post('/:id/unlink', async (req, res) => {
  res.json((await toDto([await unlinkSuggestion(req.userId, req.params.id, today())]))[0]);
});

suggestionsRouter.post('/:id/dismiss', async (req, res) => {
  res.json((await toDto([await dismissSuggestion(req.userId, req.params.id)]))[0]);
});

suggestionsRouter.post('/:id/undo', async (req, res) => {
  res.json((await toDto([await undoSuggestion(req.userId, req.params.id)]))[0]);
});

/** Tenta interpretar de novo (depois de um erro da IA, por exemplo). */
suggestionsRouter.post('/:id/retry', async (req, res) => {
  const s = await ownedSuggestion(req.userId, req.params.id);
  res.json((await toDto([await processSuggestion(s, today())]))[0]);
});
