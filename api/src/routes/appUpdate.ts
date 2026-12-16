import { readdir, stat } from 'node:fs/promises';
import path from 'node:path';
import { Router } from 'express';
import { latestRelease } from '../lib/appRelease';
import { HttpError } from '../lib/http';

/**
 * Atualização do app sem loja: o celular pergunta qual é a versão mais nova e baixa o APK.
 * Lê a pasta releases/ (montada em RELEASES_DIR), a mesma onde o build do APK grava o arquivo.
 * Sem login: o APK não tem segredo e o servidor só é alcançável pelo Tailscale.
 */
export const appUpdateRouter = Router();

const releasesDir = () => process.env.RELEASES_DIR ?? '/releases';

async function current() {
  const dir = releasesDir();
  const files = await readdir(dir).catch(() => [] as string[]);
  const release = latestRelease(files);
  if (!release) throw new HttpError(404, 'Nenhuma versão publicada');
  const file = path.join(dir, release.file);
  const { size } = await stat(file);
  return { release, file, size };
}

appUpdateRouter.get('/latest', async (_req, res) => {
  const { release, size } = await current();
  res.json({ version: release.version, build: release.build, size, url: '/app/download' });
});

appUpdateRouter.get('/download', async (_req, res) => {
  const { release, file } = await current();
  // sendFile cuida de Content-Length e de Range (retomar o download).
  res.type('application/vnd.android.package-archive');
  res.download(file, release.file);
});
