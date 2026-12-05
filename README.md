# SewWallet

App pessoal de finanças: lançamentos a pagar/receber, contas, cartões com faturas,
parcelados, fixos e relatórios de fluxo de caixa.

## Stack

| Camada | Tecnologia |
|---|---|
| App | Flutter (web durante o desenvolvimento, APK para Android) |
| API | Node + Express + TypeScript + Prisma |
| Banco | PostgreSQL |
| Infra | Docker Compose; acesso remoto via Tailscale |

## Estrutura

```
SewWallet/
├── api/                      # API Node + Express + TypeScript + Prisma
├── app/                      # App Flutter
├── docker/                   # Dockerfiles
├── docker-compose.yml        # Desenvolvimento (dados de exemplo)
├── docker-compose.prod.yml   # PC de casa (dados reais, backup)
└── .env.prod.example         # Modelo do .env.prod (segredos da produção, fora do Git)
```

## Rodando em desenvolvimento

Só precisa do Docker.

```bash
docker compose up -d --build      # sobe Postgres + API (com dados de exemplo)
docker compose logs -f api        # acompanha a API
docker compose exec api npm test  # testes das regras (faturas, saldos, fluxo de caixa)
docker compose exec api npm run db:reset   # apaga tudo e recria os dados de exemplo
```

- **App (web): http://localhost:8080.** Recompila sozinho quando você salva algo em `app/`
  (leva ~2 min); depois é só recarregar a página. Acompanhe com `docker compose logs -f web`.
- API: http://localhost:3000 (Postgres exposto em `localhost:5433` para ferramentas de banco)
- Login de exemplo: veja o topo de [api/prisma/seed.ts](api/prisma/seed.ts).
  Os dados são fictícios e as datas são relativas a hoje.
- Mudou o `schema.prisma`? `docker compose exec api npx prisma migrate dev --name <nome>`.

## Rodando em produção (PC de casa)

Roda ao lado do dev, com projeto, volumes e portas próprios.

```bash
cp .env.prod.example .env.prod    # troque senha, JWT_SECRET e PUBLIC_API_URL (IP do Tailscale)
docker compose -f docker-compose.prod.yml --env-file .env.prod up -d --build
docker compose -f docker-compose.prod.yml --env-file .env.prod logs -f api
```

| | Dev | Produção |
|---|---|---|
| App web | http://localhost:8080 | http://localhost:8081 (celular: `http://<ip-tailscale>:8081`) |
| API | http://localhost:3000 | http://localhost:3001 (celular: `http://<ip-tailscale>:3001`) |
| Postgres | `localhost:5433` | `127.0.0.1:5434` (só no próprio PC) |
| Dados | fictícios (seed) | reais, sem seed |

- **Primeiro uso**: com `ALLOW_REGISTRATION=true`, crie seu usuário pelo app; depois mude para
  `false` no `.env.prod` e rode o `up -d` de novo.
- **Backup**: o serviço `backup` faz `pg_dump` ao subir e todo dia às `BACKUP_HOUR` em `backups/`,
  mantendo `BACKUP_KEEP_DAYS` dias. Restaurar:
  `gunzip -c backups/<arquivo>.sql.gz | docker compose -f docker-compose.prod.yml --env-file .env.prod exec -T db psql -U sewwallet -d sewwallet`
- Mudou o código? Rode o `up -d --build` de novo (a produção não recompila sozinha).
- Os containers têm `restart: unless-stopped`: voltam sozinhos se o Docker Desktop iniciar com o Windows.

## Gerando o APK (Android)

O SDK do Android já vem no container do Flutter; não precisa instalar nada no Windows.

```bash
docker compose --env-file .env.prod --profile tools run --rm apk
```

- Sai em `releases/sewwallet-<versão>.apk` (fora do Git). A API padrão é o `PUBLIC_API_URL`
  do `.env.prod`; dá para trocar o servidor na tela de login.
- O celular precisa estar com o Tailscale ligado para falar com a API.
- Assinado com a chave de debug por enquanto: instale permitindo "fontes desconhecidas".
- Para lançar uma versão nova, aumente `version:` em `app/pubspec.yaml` (ex.: `1.0.0+2`).

## API

Valores em **centavos** (inteiros) e datas em `AAAA-MM-DD`. Tudo exige
`Authorization: Bearer <token>`, exceto `/health` e `/auth/*`.

| Rota | O que faz |
|---|---|
| `POST /auth/register`, `POST /auth/login`, `GET /auth/me` | Cadastro (se `ALLOW_REGISTRATION=true`), login e usuário logado |
| `GET/POST/PUT/DELETE /accounts` | Contas, com `balance` (saldo atual) e `projectedMonthEnd` |
| `GET/POST/PUT/DELETE /categories` | Categorias (padrões criadas no cadastro) |
| `GET/POST/PUT/DELETE /cards`, `GET /cards/:id/invoices` | Cartões com fatura atual e limite usado; faturas do cartão |
| `GET /invoices/:id`, `POST /invoices/:id/payments` | Fatura com compras e pagamentos; pagar total ou parcial |
| `GET /transactions` | Lançamentos agrupados por dia com saldo `realized`/`projected` no fim de cada dia. Filtros: `from`, `to`, `accountIds`, `cardIds`, `categoryIds`, `type`, `status`, `search`, `includeCards`, `forecasts=true\|false` |
| `POST /transactions` | Lançamento simples, parcelado (`installments`) ou fixo (`recurrence`); previsão com `isForecast: true`; lançamento real que abate uma previsão com `forecastId`; `counterpart: true` gera a contrapartida |
| `PUT /transactions/:id?scope=one\|future\|all`, `DELETE ...?scope=` | Editar/excluir este, este e os próximos, ou todos (fixos e parcelados). No `PUT`, `counterpart: true\|false` gera ou remove a contrapartida |
| `PATCH /transactions/:id/status` | Marcar como pago/pendente (não vale para previsões) |
| `GET /transactions/forecasts/open?type=` | Previsões abertas (para escolher qual um lançamento abate) |
| `PATCH /transactions/:id/forecast-state` | Encerrar (`CLOSED`) ou reabrir (`OPEN`) uma previsão |
| `GET /reports/cashflow` | Fluxo de caixa: `granularity=day\|week\|month`, `mode=period\|cumulative`, `basis=projected\|realized`, `from`, `to`, `accountIds`, `forecasts` |
| `GET /reports/categories`, `GET /reports/categories/detail` | Por categoria: `kind`, `basis`, `cardDate`, `from`, `to`, `forecasts` |
| `GET /reports/dashboard` | Painel do mês (`month`): saldos, receitas/despesas previsto × realizado, maiores categorias, faturas e limites, previsões e contrapartidas. Filtros: `accountIds`, `forecasts`, `counterparts` (false tira os pares origem + contrapartida dos totais) |
| `GET /reports/counterparts` | Contrapartidas do mês (pela data da contrapartida), com a origem de cada uma e totais pendente × quitado. Filtros: `accountIds` (conta da contrapartida), `cardIds` (cartão da origem), `type`, `status=PENDING\|PAID\|all` |
| `POST /suggestions/notifications` | O celular envia uma notificação de banco (`app`, `appName`, `title`, `text`, `postedAt`, `key`); a IA interpreta, vincula (se achar) e cria a sugestão pendente |
| `GET /suggestions?view=pending\|processed`, `GET /suggestions/count` | Sugestões esperando aprovação (e erros da IA), com `source` e `match` (vínculo proposto) / o que foi decidido nos últimos 30 dias |
| `POST /suggestions/:id/confirm` | Aprovar: com vínculo, dá baixa / abate a previsão / paga a fatura; sem vínculo, cria o lançamento |
| `POST /suggestions/:id/accept\|dismiss\|unlink\|undo\|retry` | Aceitar (com `transactionId` criado no formulário), recusar, desvincular (vira lançamento novo, categorizado), desfazer ou reprocessar |
| `GET /open-finance`, `POST /open-finance/items`, `POST /open-finance/items/:id/refresh`, `DELETE /open-finance/items/:id` | Conexões da Pluggy (cadastrar pelo `itemId`, ler as contas de novo, remover) |
| `PATCH /open-finance/accounts/:id` | Ligar a conta/cartão do banco a uma conta (`accountId`) ou cartão (`cardId`) do app; `syncFrom` = ler a partir de |
| `POST /open-finance/sync` | Buscar agora as transações novas (além da busca periódica) |
| `GET /report-filters`, `PUT/DELETE /report-filters/:report` | Filtro preferido de cada relatório (`dashboard`, `cashflow`, `categories`, `forecasts`, `counterparts`), sem o período |
| `GET /reports/forecasts` | Previsões do mês (`month`), com previsto/abatido/restante, fixas × avulsas e abatimentos. Filtros: `accountIds`, `cardIds`, `type`, `state=OPEN\|CLOSED\|EXPIRED\|all` |
| `GET/POST/PUT/DELETE /tags` | Tags (com quantos lançamentos usam cada uma). Lançamentos recebem `tagIds` no `POST`/`PUT /transactions`; `GET /transactions?tagIds=` filtra |
| `GET /budgets`, `PUT/DELETE /budgets/:categoryId` | Orçamento mensal (`amount`) de uma categoria de despesa |
| `GET /reports/budgets` | Orçado × gasto do mês (`month`): previsto, realizado, ritmo, situação, 6 meses de histórico e gasto fora do orçamento. Filtros: `accountIds`, `forecasts`, `counterparts` (padrão `false`) |
| `GET /reports/tags` | Despesas e receitas por tag no intervalo (`from`, `to`, `forecasts`) |
| `POST /accounts/:id/ofx/preview`, `POST /accounts/:id/ofx/import` | Importar extrato OFX de uma conta (prévia e importação) |
| `GET /reminders?days=` | O que vence até hoje + `days` e não foi pago (despesas em conta e faturas, atrasados inclusos) e o saldo das contas; usado pelos lembretes e pelo widget |

## Ambientes

- **Desenvolvimento**: qualquer PC com Docker. Banco com dados fictícios, descartável.
- **Produção**: PC de casa. Dados reais, backup automático, acesso pelo celular via Tailscale.

## Regras de negócio (decisões)

- Finanças separadas por usuário (login com usuário e senha).
- Lançamentos: receita, despesa ou transferência; status pendente ou pago.
- Saldo diário na tela de lançamentos: **realizado** (só pagos) e **previsto** (pagos + pendentes).
- Cartão: a compra entra na fatura conforme o dia de fechamento (configurável se o próprio
  dia conta na fatura atual ou na próxima). A fatura afeta o saldo da conta na data de vencimento.
- Pendentes atrasados ficam na data original, destacados; no saldo previsto contam como se
  fossem pagos hoje.
- Parcelados geram uma parcela real por mês, cada uma na fatura correta.
- Fixos sem data final são projetados para os próximos 12 meses.
- Fluxo de caixa com filtro de período começa do zero; sem filtro, saldo acumulado desde o
  início. Visões por dia, semana e mês.
- **Previsões** (a pagar / a receber): valores estimados até uma data (ex.: R$ 100 de gasolina
  até o dia 10). Podem ser avulsas ou fixas, em conta ou no cartão; não podem ser parceladas.
  - Lançamentos reais vinculados **abatem** a previsão; ela conta pelo que ainda falta abater.
  - Encerrada pelo usuário ("OK") ou **expirada** (a data passou), deixa de contar, mas fica no histórico.
  - Aparecem na lista de lançamentos em qualquer visão do cartão (também quando as compras estão
    agrupadas na fatura) e no detalhe da fatura, separadas das compras.
  - Entram no previsto da lista e dos relatórios com "Considerar previsões" (padrão nas
    Configurações, começa marcado). Nunca entram no realizado, no saldo das contas, no total da
    fatura, no valor a pagar nem no limite do cartão.
- **Contrapartida** (ex.: compra no cartão para um amigo que paga depois): lançamento de tipo
  oposto e mesmo valor, com a descrição "Compensação de: <descrição da origem>", que zera o de origem.
  - Origem no cartão: entra na conta que paga a fatura, na data de vencimento da fatura.
    Origem em conta: mesma conta e mesma data.
  - Os dois ficam ligados. O valor muda nos dois. A data também, exceto quando a origem é no
    cartão: aí a contrapartida segue o vencimento da fatura. Excluir um exclui o outro.
  - Parcelados e fixos: cada parcela/ocorrência tem a sua contrapartida.
  - Não vale para transferências, previsões e pagamentos de fatura.
- **Início**: painel do mês com saldos, resultado, faturas, limites, maiores gastos, previsões e
  contrapartidas. Filtros de contas, previsões e contrapartidas; sem período (o mês anda com ‹ ›).
- **Filtro preferido** (★ no topo do Início e de cada relatório): um por tela, salvo no servidor
  (vale no celular e na web) e aplicado ao abrir. O período não entra. Gerenciar em
  Configurações → Filtros salvos.
- **Novo lançamento**: o "+" abre os atalhos Despesa, Receita, Transferência e Cartão; o tipo e o
  cartão vêm do atalho (o formulário não tem mais a escolha Conta/Cartão). No cartão, só compra:
  estornos entram pela importação OFX.
- **Notificações dos bancos** (só no app Android; Configurações → Notificações dos bancos):
  - O serviço nativo (`BankNotificationService.kt`) lê as notificações dos apps marcados que falam
    de valor (R$) e envia para a API, mesmo com o app fechado. Sem conexão, guarda numa fila.
    Precisa liberar "Acesso a notificações" (em APK fora da loja, antes "Permitir configurações
    restritas" nas informações do app) e, de preferência, tirar o app da economia de bateria.
  - A IA (`AI_API_KEY`, `AI_BASE_URL`, `AI_MODEL` no `.env.prod`; padrão DeepSeek `deepseek-flash`,
    qualquer API no formato da OpenAI serve) extrai tipo, valor, data, conta/cartão (pelo final do
    cartão, cadastrado no cartão) e categoria (aprendendo com os lançamentos recentes).
  - Depois vem o mesmo **vínculo pela IA** do Open Finance (abaixo): nada recebe baixa sozinho, tudo
    vira **sugestão** para aprovar (Início → ✨). O texto das notificações dos apps marcados vai para
    o serviço de IA.
- **Open Finance** (Pluggy; Configurações → Open Finance, ou o 🏦 na tela de Sugestões):
  - Credenciais `PLUGGY_CLIENT_ID` / `PLUGGY_CLIENT_SECRET` no `.env.prod` (painel da Pluggy). O banco é
    conectado na Pluggy (ex.: Meu Pluggy) e cadastrado no app pelo **item id**; cada conta/cartão do
    banco é ligado a uma conta/cartão do app (sem ligação, não sincroniza).
  - A API busca as transações novas a cada `OPEN_FINANCE_SYNC_MINUTES` (padrão 60; a API fica atrás do
    Tailscale, então não há webhook) e no botão ⟳. Só as confirmadas pelo banco (`POSTED`) e a partir
    do "ler a partir de" (padrão: 7 dias antes de conectar). A mesma transação nunca entra duas vezes.
  - Conta: valor negativo = saída. Cartão: positivo = compra, negativo = estorno; o "pagamento recebido"
    da fatura no cartão é ignorado (entra pelo débito na conta). 1ª parcela de compra parcelada vira a
    compra inteira (o app cria as parcelas); as outras parcelas se vinculam às já lançadas.
- **Vínculo pela IA** (notificações e Open Finance), uma chamada por movimentação:
  1. Candidatos do mesmo tipo: a pagar/receber **pendentes** (de 45 dias antes a 15 depois, valor ±30%),
     **já pagos** iguais (±3 dias, ex.: lançado à mão), **previsões** abertas, **faturas** dos cartões
     pagos pela conta (saídas), **compras no cartão** já lançadas (±5 dias ou a mesma parcela) e a mesma
     movimentação pendente na **outra origem**. Já vinculados a outra sugestão ou com id de extrato
     ficam de fora. Sem candidatos, a IA nem é chamada.
  2. A IA escolhe no máximo um (ids curtos `c1`, `c2`... — não inventa id real) e diz o motivo.
  3. Sem vínculo: a IA categoriza (Open Finance; a notificação já vem categorizada).
  4. **Sempre** fica pendente para aprovação. Aprovar: pendente recebe baixa no dia e pelo **valor do
     banco** (a data original fica guardada); já pago / compra no cartão só é confirmado; previsão
     recebe um lançamento que a abate; fatura recebe o pagamento. "Desvincular" vira lançamento novo.
     Desfazer a aprovação volta o vinculado exatamente como era.
  - Notificação e Open Finance da mesma movimentação viram uma só: fica a do Open Finance (com o id do
    banco), herdando descrição, categoria e vínculo da notificação; a outra vai para Processadas como
    "juntada".
- **Tags**: marcadores livres (ex.: "viagem") que juntam lançamentos de categorias diferentes.
  Parcelas e ocorrências de fixos recebem as mesmas tags; editar com "este e os próximos"/"todos"
  troca as tags do grupo. Filtro na aba Lançamentos e relatório "Por tag".
- **Orçamentos**: um valor mensal por categoria de despesa (o mesmo todo mês). Gasto = despesas
  pendentes e pagas + compras no cartão pela data da compra (estornos abatem); com "Considerar
  previsões", o que falta das previsões também. Por padrão as compras com contrapartida não gastam
  o orçamento. Situação: estourou (> 100%), quase no limite (≥ 80%), acima do ritmo (o já pago passou
  da fração do mês que já correu) ou no ritmo. Aparece no Início e no relatório "Orçamentos".
- **Extrato OFX da conta** (Contas → ⤒): concilia com tudo o que mexe na conta (despesas, receitas,
  transferências, pagamento de fatura) pelo id do arquivo ou pelo mesmo valor a até 3 dias; os
  pendentes conciliados recebem baixa na data do extrato. Os novos entram pagos.
- **Lembretes de vencimento** (só Android; Configurações → Lembretes de vencimento): uma notificação
  por dia, no horário escolhido, com as despesas pendentes em conta e as faturas a pagar até N dias
  à frente (atrasados sempre). Um item vem com "Marcar como pago"; vários viram uma lista com o total.
  Roda com o app fechado (WorkManager, `ReminderWorker.kt`), direto na API (precisa do Tailscale).
- **Widget** (só Android): saldo das contas hoje e no fim do mês, o que vence e atalhos Despesa/Receita
  que abrem o formulário. Atualiza quando algo muda no app, a cada 2 h e no botão ⟳.
