import type { NextFunction, Request, Response } from 'express';
import { Prisma } from '@prisma/client';
import { prisma } from '../db';

/** Por quanto tempo uma resposta fica guardada (a fila do app reenvia bem antes disso). */
const KEEP_DAYS = 30;

/**
 * POST com o cabeçalho `Idempotency-Key`: a primeira resposta de sucesso fica guardada e um
 * reenvio com a mesma chave recebe essa resposta, sem executar de novo. É o que impede o
 * lançamento feito offline de entrar duas vezes quando a primeira tentativa chegou ao servidor
 * mas a resposta se perdeu no caminho.
 */
export async function idempotent(req: Request, res: Response, next: NextFunction) {
  const key = req.header('Idempotency-Key');
  if (req.method !== 'POST' || !key || key.length > 100) return next();
  try {
    const done = await prisma.idempotencyKey.findUnique({ where: { userId_key: { userId: req.userId, key } } });
    if (done) {
      res.setHeader('Idempotent-Replay', 'true');
      res.status(done.status).json(done.body);
      return;
    }
  } catch (e) {
    return next(e);
  }

  const send = res.json.bind(res);
  res.json = (body: unknown) => {
    if (res.statusCode >= 400) return send(body);
    // Guarda antes de responder: se a resposta se perder, o reenvio já encontra a chave.
    prisma.idempotencyKey
      .create({
        data: {
          userId: req.userId,
          key,
          status: res.statusCode,
          body: body === undefined ? Prisma.JsonNull : (body as Prisma.InputJsonValue),
        },
      })
      .catch(() => {})
      .finally(() => send(body));
    if (Math.random() < 0.02) {
      prisma.idempotencyKey
        .deleteMany({ where: { createdAt: { lt: new Date(Date.now() - KEEP_DAYS * 86_400_000) } } })
        .catch(() => {});
    }
    return res;
  };
  next();
}
