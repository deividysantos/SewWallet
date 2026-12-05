import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/screens/open_finance_screen.dart';
import 'package:sewwallet/screens/suggestions_screen.dart';
import 'package:sewwallet/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

/// Open Finance: sugestão vinculada pela IA a uma conta a pagar, sempre aprovada pelo usuário.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SewFonts.enabled = false;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final linked = {
    ...FakeApi.suggestion,
    'source': 'OPEN_FINANCE',
    'app': 'pluggy',
    'appName': 'Itaú',
    'title': 'Conta corrente',
    'text': 'PAG BOLETO COPASA',
    'cardId': null,
    'accountId': 'a1',
    'channel': 'OTHER',
    'description': 'PAG BOLETO SANEAMENTO',
    'amount': 9135,
    'match': {
      'kind': 'TRANSACTION',
      'id': 't9',
      'description': 'Conta de água',
      'amount': 8960,
      'date': '2026-11-14',
      'status': 'PENDING',
      'reason': 'Boleto de saneamento: é a conta de água',
      'confidence': 0.92,
      'missing': false,
    },
  };

  testWidgets('vinculada: mostra o vínculo, aprova com "Dar baixa" e desvincula', (tester) async {
    final fake = FakeApi();
    fake.routes['GET /suggestions'] = (_) => {
      'aiConfigured': true,
      'items': [linked],
    };
    fake.routes['POST /suggestions/s1/unlink'] = (_) => {...linked, 'match': null};
    final api = await pumpScreen(tester, const SuggestionsScreen(), api: fake);
    expect(find.text('Vinculado a: Conta de água'), findsOneWidget);
    expect(find.textContaining('vence 14/11'), findsOneWidget);
    expect(find.textContaining('o valor passa a'), findsOneWidget, reason: 'valor do banco difere do previsto');
    expect(find.textContaining('Open Finance · Itaú'), findsOneWidget);
    expect(find.text('Editar'), findsNothing, reason: 'com vínculo, a escolha é aprovar ou desvincular');

    await tester.tap(find.byKey(const ValueKey('accept-s1')));
    await tester.pumpAndSettle();
    expect(api.lastBody('POST', '/suggestions/s1/confirm'), <String, dynamic>{});
    expect(find.text('Baixa dada: Conta de água'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('unlink-s1')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/suggestions/s1/unlink'), hasLength(1));
  });

  testWidgets('tela do Open Finance: liga a conta do banco a uma conta do app', (tester) async {
    final fake = FakeApi();
    fake.routes['GET /open-finance'] = (_) => {
      'configured': true,
      'items': [
        {
          'id': 'i1',
          'itemId': 'item-123',
          'name': 'Itaú',
          'status': 'UPDATED',
          'lastSyncAt': null,
          'lastError': null,
          'accounts': [
            {
              'id': 'oa1',
              'pluggyId': 'p1',
              'type': 'BANK',
              'name': 'Conta corrente',
              'number': '1234',
              'accountId': null,
              'cardId': null,
              'syncFrom': '2026-11-27',
              'lastSyncAt': null,
            },
          ],
        },
      ],
    };
    fake.routes['PATCH /open-finance/accounts/oa1'] = (req) => fake.routes['GET /open-finance']!(req);
    final api = await pumpScreen(tester, const OpenFinanceScreen(), api: fake);
    expect(find.textContaining('Não sincroniza'), findsOneWidget);
    await tester.tap(find.text('Conta corrente · 1234'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nubank').last);
    await tester.pumpAndSettle();
    expect(api.lastBody('PATCH', '/open-finance/accounts/oa1'), {'accountId': 'a1', 'cardId': null});
  });
}
