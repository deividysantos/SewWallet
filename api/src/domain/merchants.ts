import { splitInstallment } from './ofx';

/**
 * Chave de um nome de estabelecimento como chega na notificação ou no OFX: sem "parcela x/y",
 * sem acento, maiúsculas, pontuação e espaços repetidos viram um espaço.
 * "Pag*José da Silva - Parcela 2/5" → "PAG JOSE DA SILVA".
 */
export function merchantKey(raw: string): string {
  return splitInstallment(raw)
    .name.normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, ' ')
    .trim()
    .slice(0, 200);
}

export interface AliasLike {
  key: string;
  name: string;
}

/** Busca o nome escolhido para cada nome cru (ignora nomes vazios). */
export function aliasLookup(aliases: AliasLike[]): (raw: string | null | undefined) => string | null {
  const byKey = new Map(aliases.map((a) => [a.key, a.name]));
  return (raw) => {
    if (!raw) return null;
    const key = merchantKey(raw);
    return key ? (byKey.get(key) ?? null) : null;
  };
}
