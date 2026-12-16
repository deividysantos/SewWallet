import { describe, expect, it } from 'vitest';
import { latestRelease, parseRelease } from '../src/lib/appRelease';

describe('releases do app', () => {
  it('lê versão e build do nome do APK', () => {
    expect(parseRelease('sewwallet-0.12.5-22.apk')).toEqual({ file: 'sewwallet-0.12.5-22.apk', version: '0.12.5', build: 22 });
  });

  it('ignora o que não é APK do app', () => {
    expect(parseRelease('sewwallet-0.12.5-22.apk.tmp')).toBeNull();
    expect(parseRelease('outro-1.0.0-1.apk')).toBeNull();
    expect(parseRelease('.gitkeep')).toBeNull();
  });

  it('escolhe o maior build (não a ordem do texto)', () => {
    const files = ['sewwallet-0.12.4-21.apk', 'sewwallet-0.12.10-100.apk', 'sewwallet-0.12.5-22.apk', 'notas.txt'];
    expect(latestRelease(files)?.file).toBe('sewwallet-0.12.10-100.apk');
  });

  it('sem APK, não há release', () => {
    expect(latestRelease([])).toBeNull();
    expect(latestRelease(['notas.txt'])).toBeNull();
  });
});
