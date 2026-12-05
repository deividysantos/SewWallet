import { describe, expect, it } from 'vitest';
import { buildLinkPrompt, MAX_CANDIDATES, parseLinkResult, rankCandidates, type Candidate, type Movement } from '../src/domain/linking';
import type { PromptContext } from '../src/domain/notifications';
import {
  buildCategorizePrompt,
  normalizePluggyTransaction,
  parseCategorizeResult,
  type OfMovement,
  type PluggyTransaction,
} from '../src/domain/openFinance';

const movement = (p: Partial<Movement> = {}): Movement => ({
  source: 'OPEN_FINANCE',
  type: 'EXPENSE',
  amount: 18990,
  date: '2026-12-03',
  description: 'CEMIG DISTRIBUICAO',
  merchant: 'CEMIG',
  where: 'Itaú',
  onCard: false,
  installment: null,
  raw: 'PAG BOLETO CEMIG',
  ...p,
});

const cand = (p: Partial<Candidate>): Candidate => ({
  kind: 'TRANSACTION',
  id: 'tx',
  description: 'Conta de luz',
  amount: 18000,
  date: '2026-12-05',
  status: 'PENDING',
  where: 'Itaú',
  category: 'Moradia',
  installment: null,
  ...p,
});

describe('vínculo pela IA: prompt', () => {
  it('a IA vê ids curtos, valores em reais e o tipo de cada candidato', () => {
    const { system, user } = buildLinkPrompt(movement(), [
      cand({ id: 'real_id_1' }),
      cand({ kind: 'FORECAST', id: 'real_id_2', description: 'Mercado', status: null }),
    ]);
    expect(system).toContain('SOMENTE um JSON');
    expect(user).toContain('"id": "c1"');
    expect(user).toContain('"id": "c2"');
    expect(user).not.toContain('real_id_1');
    expect(user).toContain('"valor": "189.90"');
    expect(user).toContain('"tipo": "FORECAST"');
    expect(user).toContain('PAG BOLETO CEMIG');
  });
});

describe('vínculo pela IA: resposta', () => {
  const list = [cand({ id: 'a' }), cand({ id: 'b' })];

  it('c2 vira o segundo candidato', () => {
    const r = parseLinkResult({ matchId: 'c2', confidence: 0.9, reason: 'Mesma conta de luz' }, list);
    expect(r.match?.id).toBe('b');
    expect(r.confidence).toBe(0.9);
    expect(r.reason).toBe('Mesma conta de luz');
  });

  it('id inventado ou fora da lista: sem vínculo', () => {
    expect(parseLinkResult({ matchId: 'c9' }, list).match).toBeNull();
    expect(parseLinkResult({ matchId: 'a' }, list).match).toBeNull();
    expect(parseLinkResult({ matchId: null, reason: 'nenhum' }, list).match).toBeNull();
  });

  it('confiança fica entre 0 e 1', () => {
    expect(parseLinkResult({ matchId: 'c1', confidence: 7 }, list).confidence).toBe(1);
  });
});

describe('vínculo pela IA: candidatos', () => {
  it('valor exato e a outra origem vêm primeiro; corta no máximo', () => {
    const many = Array.from({ length: 40 }, (_, i) => cand({ id: `t${i}`, amount: 10000 + i * 100 }));
    const exact = cand({ id: 'exato', amount: 18990, date: '2026-11-25' });
    const other = cand({ kind: 'SUGGESTION', id: 'notif', amount: 18990 });
    const ranked = rankCandidates(movement(), [...many, exact, other]);
    expect(ranked).toHaveLength(MAX_CANDIDATES);
    expect(ranked[0].id).toBe('notif');
    expect(ranked[1].id).toBe('exato');
  });
});

const ptx = (p: Partial<PluggyTransaction>): PluggyTransaction => ({
  id: 'p1',
  description: 'Compra',
  amount: -50,
  date: '2026-12-03T00:00:00.000Z',
  type: 'DEBIT',
  status: 'POSTED',
  ...p,
});

describe('Open Finance: transação da Pluggy', () => {
  it('conta: negativo é saída, em centavos; Pix pelo tipo da operação', () => {
    const r = normalizePluggyTransaction(
      ptx({ amount: -87.4, operationType: 'PIX', paymentData: { receiver: { name: 'João' } } }),
      'BANK',
    );
    expect(r).toMatchObject({ ignore: false, type: 'EXPENSE', amount: 8740, channel: 'PIX', date: '2026-12-03', merchant: 'João' });
  });

  it('conta: positivo é entrada', () => {
    expect(normalizePluggyTransaction(ptx({ amount: 2500, type: 'CREDIT' }), 'BANK')).toMatchObject({ type: 'INCOME', amount: 250000 });
  });

  it('cartão: positivo é compra; negativo é estorno', () => {
    expect(normalizePluggyTransaction(ptx({ amount: 159.2 }), 'CREDIT')).toMatchObject({ type: 'EXPENSE', channel: 'CARD' });
    expect(normalizePluggyTransaction(ptx({ amount: -30, description: 'Estorno Loja' }), 'CREDIT')).toMatchObject({ type: 'INCOME' });
  });

  it('cartão: pagamento da fatura é ignorado (já entra pela conta)', () => {
    expect(normalizePluggyTransaction(ptx({ amount: -1500, description: 'Pagamento recebido' }), 'CREDIT')).toMatchObject({
      ignore: true,
    });
  });

  it('cartão: 1ª parcela vira a compra inteira; as outras só a parcela', () => {
    const first = normalizePluggyTransaction(
      ptx({
        amount: 100,
        creditCardMetadata: { installmentNumber: 1, totalInstallments: 3, totalAmount: 300, purchaseDate: '2026-12-01T00:00:00.000Z' },
      }),
      'CREDIT',
    );
    expect(first).toMatchObject({ amount: 30000, installments: 3, installment: '1/3', installmentAmount: 10000, date: '2026-12-01' });
    const second = normalizePluggyTransaction(
      ptx({ amount: 100, creditCardMetadata: { installmentNumber: 2, totalInstallments: 3, totalAmount: 300 } }),
      'CREDIT',
    );
    expect(second).toMatchObject({ amount: 10000, installments: null, installment: '2/3', installmentNumber: 2 });
  });

  it('sem valor ou sem data é ignorada', () => {
    expect(normalizePluggyTransaction(ptx({ amount: 0 }), 'BANK').ignore).toBe(true);
    expect(normalizePluggyTransaction(ptx({ date: 'ontem' }), 'BANK').ignore).toBe(true);
  });
});

const ctx: PromptContext = {
  today: '2026-12-04',
  accounts: [],
  cards: [],
  categories: { EXPENSE: [{ id: 'cat_luz', name: 'Moradia' }], INCOME: [{ id: 'cat_sal', name: 'Salário' }] },
  history: [{ description: 'Conta de luz', merchant: 'CEMIG', categoryId: 'cat_luz' }],
};

describe('Open Finance: categorização', () => {
  const m = normalizePluggyTransaction(ptx({ amount: -189.9, description: 'CEMIG' }), 'BANK') as OfMovement & { ignore: false };

  it('prompt leva só as categorias do tipo e o histórico', () => {
    const { user } = buildCategorizePrompt(m, 'PAG BOLETO CEMIG', ctx);
    expect(user).toContain('cat_luz');
    expect(user).not.toContain('cat_sal');
    expect(user).toContain('PAG BOLETO CEMIG');
  });

  it('categoria de outro tipo ou inventada vira null', () => {
    expect(parseCategorizeResult({ description: 'Conta de luz', categoryId: 'cat_sal' }, 'EXPENSE', ctx).categoryId).toBeNull();
    expect(parseCategorizeResult({ description: 'Conta de luz', categoryId: 'cat_luz' }, 'EXPENSE', ctx)).toMatchObject({
      description: 'Conta de luz',
      categoryId: 'cat_luz',
    });
  });
});
