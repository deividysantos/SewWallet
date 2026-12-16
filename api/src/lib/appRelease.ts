/** APKs publicados em releases/ (sewwallet-<versão>-<build>.apk), usados pelo atualizador do app. */
export interface AppRelease {
  file: string;
  /** Versão de exibição, ex.: 0.12.5. */
  version: string;
  /** Número do build (versionCode do Android): é ele que decide qual é a mais nova. */
  build: number;
}

const FILE = /^sewwallet-(\d+\.\d+\.\d+)-(\d+)\.apk$/;

export function parseRelease(file: string): AppRelease | null {
  const m = FILE.exec(file);
  return m ? { file, version: m[1]!, build: Number(m[2]) } : null;
}

/** A release de maior build entre os nomes de arquivo informados (ignora o que não for APK do app). */
export function latestRelease(files: string[]): AppRelease | null {
  let best: AppRelease | null = null;
  for (const file of files) {
    const r = parseRelease(file);
    if (r && (!best || r.build > best.build)) best = r;
  }
  return best;
}
