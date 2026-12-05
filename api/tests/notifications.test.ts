import { describe, expect, it } from 'vitest';
import {
  buildPrompt,
  localDate,
  parseAiResult,
  type PromptContext,
} from '../src/domain/notifications';

const ctx: PromptContext = {
  today: '2026-11-19',
  accounts: [
    { id: 'acc_nu', name: 'Nubank conta' },
    { id: 'acc_itau', name: 'Itaú' },
  ],
  cards: [{ id: 'card_roxo', name: 'Roxinho', lastDigits: '4821', paymentAccountName: 'Nubank conta' }],
  categories: {
    EXPENSE: [{ id: 'cat_comb', name: 'Combustível' }],
    INCOME: [{ id: 'cat_reemb', name: 'Reembolsos' }],
  },
  history: [{ description: 'Posto Ipiranga', merchant: null, categoryId: 'cat_comb' }],
};

describe('prompt', () => {
  it('leva categorias, cartões, histórico e a notificação', () => {
    const { system, user } = buildPrompt(
      { app: 'com.nu.production', appName: 'Nubank', title: 'Compra', text: 'R$ 87,40 final 4821', postedAt: '2026-11-19T18:00:00-03:00' },
      ctx,
    );
    expect(system).toContain('SOMENTE um JSON');
    expect(user).toContain('"lastDigits": "4821"');
    expect(user).toContain('Posto Ipiranga');
    expect(user).toContain('R$ 87,40 final 4821');
  });
});

describe('resposta da IA', () => {
  it('ids inventados viram null e a categoria tem que ser do tipo certo', () => {
    const r = parseAiResult(
      { isTransaction: true, type: 'EXPENSE', channel: 'CARD', amount: 8740, date: '2026-11-19', cardId: 'card_falso', categoryId: 'cat_reemb' },
      ctx,
      '2026-11-19',
    );
    expect(r.cardId).toBeNull();
    expect(r.categoryId).toBeNull();
  });

  it('data inválida cai para a da notificação; sem valor não é movimentação', () => {
    const r = parseAiResult({ isTransaction: true, type: 'EXPENSE', amount: 100, date: 'ontem' }, ctx, '2026-11-18');
    expect(r.date).toBe('2026-11-18');
    const s = parseAiResult({ isTransaction: true, type: 'EXPENSE', amount: null }, ctx, '2026-11-18');
    expect(s.isTransaction).toBe(false);
  });

  it('não-movimentação passa direto', () => {
    const r = parseAiResult({ isTransaction: false, reason: 'Fatura fechou' }, ctx, '2026-11-18');
    expect(r).toMatchObject({ isTransaction: false, reason: 'Fatura fechou' });
  });

  it('dia da notificação no fuso de São Paulo', () => {
    expect(localDate('2026-11-20T01:30:00Z', 'America/Sao_Paulo')).toBe('2026-11-19');
  });
});

