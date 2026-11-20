import { describe, expect, it } from 'vitest';
import { aliasLookup, merchantKey } from '../src/domain/merchants';

describe('merchantKey', () => {
  it('ignora acento, caixa, pontuação e parcela', () => {
    expect(merchantKey('Pag*José da  Silva - Parcela 2/5')).toBe('PAG JOSE DA SILVA');
    expect(merchantKey('PAG *JOSE DA SILVA')).toBe('PAG JOSE DA SILVA');
    expect(merchantKey('  ifd*Rest. Sabor  ')).toBe('IFD REST SABOR');
  });

  it('nome só de pontuação dá chave vazia', () => {
    expect(merchantKey('***')).toBe('');
  });
});

describe('aliasLookup', () => {
  const find = aliasLookup([{ key: 'PAG JOSE DA SILVA', name: 'Padaria do Zé' }]);

  it('troca pelo nome escolhido, venha como vier', () => {
    expect(find('PAG*JOSE DA SILVA')).toBe('Padaria do Zé');
    expect(find('pag josé da silva parcela 1/3')).toBe('Padaria do Zé');
  });

  it('sem vínculo ou sem nome, nada', () => {
    expect(find('OUTRA LOJA')).toBeNull();
    expect(find(null)).toBeNull();
    expect(find('')).toBeNull();
  });
});
