import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/models/ledger.dart';
import 'package:sewwallet/screens/suggestions_screen.dart';
import 'package:sewwallet/screens/transaction_form.dart';
import 'package:sewwallet/state/session.dart';
import 'package:sewwallet/theme.dart';
import 'package:sewwallet/widgets/offline_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

Finder field(String label) => find.widgetWithText(TextFormField, label);

/// Modo offline: leituras guardadas e fila do que foi lançado sem conexão.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SewFonts.enabled = false;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('sem conexão, a leitura volta a última resposta guardada', () async {
    final fake = FakeApi();
    final session = Session(httpClient: fake.client)
      ..token = 'token'
      ..serverUrl = 'http://api';
    final online = await session.api.get('/accounts') as List;
    expect(session.offline.online, isTrue);

    fake.down = true;
    final offline = await session.api.get('/accounts') as List;
    expect(offline.length, online.length);
    expect(session.offline.online, isFalse);
    expect(session.offline.staleSince, isNotNull);

    // Sem versão guardada: erro de conexão.
    await expectLater(session.api.get('/cards'), throwsA(isA<Object>()));

    fake.down = false;
    await session.api.get('/accounts');
    expect(session.offline.online, isTrue);
    expect(session.offline.staleSince, isNull);
  });

  testWidgets('lançamento sem conexão vai para a fila e sobe depois, sem duplicar', (tester) async {
    final api = await pumpScreen(tester, launcher((ctx) => TransactionForm.open(ctx)));
    await tapText(tester, 'abrir');
    api.down = true;
    await tester.enterText(field('Valor'), '5000');
    await tester.enterText(field('Descrição'), 'Pão');
    await tapText(tester, 'Salvar');

    expect(find.textContaining('Sem conexão: guardado no celular'), findsOneWidget);
    final offline = lastSession.offline;
    expect(offline.queue, hasLength(1));
    expect(offline.queue.single.label, 'Pão');
    expect(offline.queue.single.amount, 5000);
    final key = offline.queue.single.id;

    api.down = false;
    expect(await offline.sync(lastSession.api), 1);
    expect(offline.queue, isEmpty);
    final sent = api.calls('POST', '/transactions').last;
    expect(sent.headers['Idempotency-Key'], key, reason: 'o servidor descarta reenvio com a mesma chave');
    expect(api.lastBody('POST', '/transactions')['amount'], 5000);
  });

  testWidgets('aceitar sugestão sem conexão some da lista e confirma depois', (tester) async {
    final api = await pumpScreen(tester, const SuggestionsScreen());
    api.down = true;
    await tester.tap(find.byKey(const ValueKey('accept-s1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('accept-s1')), findsNothing);
    expect(find.textContaining('Envia quando voltar'), findsOneWidget);
    final offline = lastSession.offline;
    expect(offline.queue.single.path, '/suggestions/s1/confirm');

    api.down = false;
    await offline.sync(lastSession.api);
    expect(api.lastBody('POST', '/suggestions/s1/confirm'), {'cardId': 'c1'});
    expect(offline.queue, isEmpty);
  });

  testWidgets('editar sugestão sem conexão: ao subir cria o lançamento e marca a sugestão', (tester) async {
    final api = await pumpScreen(tester, const SuggestionsScreen());
    await tapText(tester, 'Editar');
    api.down = true;
    await tapText(tester, 'Salvar');
    final offline = lastSession.offline;
    expect(offline.queue.single.acceptSuggestionId, 's1');

    api.down = false;
    await offline.sync(lastSession.api);
    expect(api.lastBody('POST', '/suggestions/s1/accept'), {'transactionId': 'tNew'});
  });

  testWidgets('servidor recusa: fica marcado na fila em vez de sumir', (tester) async {
    final api = await pumpScreen(tester, launcher((ctx) => TransactionForm.open(ctx, type: TxType.expense)));
    await tapText(tester, 'abrir');
    api.down = true;
    await tester.enterText(field('Valor'), '1000');
    await tester.enterText(field('Descrição'), 'Café');
    await tapText(tester, 'Salvar');

    api.down = false;
    api.routes.remove('POST /transactions'); // 404: "sem rota"
    final offline = lastSession.offline;
    expect(await offline.sync(lastSession.api), 0);
    expect(offline.queue.single.error, isNotNull);
  });

  testWidgets('faixa mostra sem conexão e o que espera envio', (tester) async {
    final api = await pumpScreen(tester, const Scaffold(bottomNavigationBar: OfflineBar()));
    expect(find.byKey(const ValueKey('offlineBar')), findsNothing);
    api.down = true;
    await lastSession.api.get('/accounts');
    await tester.pump();
    expect(find.textContaining('Sem conexão · dados de'), findsOneWidget);
  });
}
