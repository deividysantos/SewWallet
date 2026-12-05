import { createApp } from './app';
import { prisma } from './db';
import { env } from './env';
import { startOpenFinanceScheduler } from './services/openFinance';

const server = createApp().listen(env.port, () => {
  console.log(`SewWallet API ouvindo na porta ${env.port}`);
});

// Open Finance: busca transações novas de tempos em tempos (só com a Pluggy configurada).
const stopOpenFinance = startOpenFinanceScheduler();

const shutdown = () => {
  stopOpenFinance?.();
  server.close(() => {
    void prisma.$disconnect().finally(() => process.exit(0));
  });
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
