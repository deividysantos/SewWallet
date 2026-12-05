import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/screens/merchant_aliases_screen.dart';
import 'package:sewwallet/screens/suggestions_screen.dart';
import 'package:sewwallet/theme.dart';
import 'package:sewwallet/widgets/merchant_alias.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

/// Novidades da 0.10 (parte 2): aceitar sugestão com um toque e lembrar nomes de estabelecimentos.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SewFonts.enabled = false;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('aceitar sugestão', () {
    testWidgets('um toque cria no cartão identificado e dá para desfazer', (tester) async {
      final api = await pumpScreen(tester, const SuggestionsScreen());
      expect(find.text('Roxinho'), findsOneWidget, reason: 'mostra onde vai entrar');
      await tester.tap(find.byKey(const ValueKey('accept-s1')));
      await tester.pumpAndSettle();
      expect(api.lastBody('POST', '/suggestions/s1/confirm'), {'cardId': 'c1'});
      expect(find.text('Lançado: Posto Shell'), findsOneWidget);

      await tester.tap(find.text('Desfazer'));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/suggestions/s1/undo'), hasLength(1));
    });

    testWidgets('sem conta identificada usa a primeira e avisa', (tester) async {
      final fake = FakeApi();
      fake.routes['GET /suggestions'] = (_) => {
        'aiConfigured': true,
        'items': [
          {...FakeApi.suggestion, 'cardId': null, 'accountId': null, 'channel': 'PIX'},
        ],
      };
      final api = await pumpScreen(tester, const SuggestionsScreen(), api: fake);
      expect(find.textContaining('conta padrão'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('accept-s1')));
      await tester.pumpAndSettle();
      expect(api.lastBody('POST', '/suggestions/s1/confirm'), {'accountId': 'a1'});
    });

    testWidgets('sem valor: aceitar fica desligado e pede para editar', (tester) async {
      final fake = FakeApi();
      fake.routes['GET /suggestions'] = (_) => {
        'aiConfigured': true,
        'items': [
          {...FakeApi.suggestion, 'amount': null},
        ],
      };
      await pumpScreen(tester, const SuggestionsScreen(), api: fake);
      final accept = tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('accept-s1')));
      expect(accept.onPressed, isNull);
      expect(find.textContaining('use Editar'), findsOneWidget);
    });

    testWidgets('nome cru do banco aparece quando difere do nome do lançamento', (tester) async {
      final fake = FakeApi();
      fake.routes['GET /suggestions'] = (_) => {
        'aiConfigured': true,
        'items': [
          {...FakeApi.suggestion, 'merchant': 'PAG*JOSEDASILVA', 'description': 'Padaria do Zé'},
        ],
      };
      await pumpScreen(tester, const SuggestionsScreen(), api: fake);
      expect(find.text('Padaria do Zé'), findsOneWidget);
      expect(find.text('No banco: PAG*JOSEDASILVA'), findsOneWidget);
    });
  });

  group('editar sugestão: conta ou cartão', () {
    testWidgets('veio como cartão, troca para conta e lança na conta', (tester) async {
      final api = await pumpScreen(tester, const SuggestionsScreen());
      await tapText(tester, 'Editar');
      expect(find.byKey(const ValueKey('onCardSwitch')), findsOneWidget);
      await tapText(tester, 'Conta');
      await tapText(tester, 'Salvar');
      final body = api.lastBody('POST', '/transactions');
      expect(body['cardId'], isNull);
      expect(body['accountId'], 'a1');
      expect(body['amount'], 8740);
      expect(api.calls('POST', '/suggestions/s1/accept'), hasLength(1));
    });

    testWidgets('veio como conta, troca para cartão e lança no cartão', (tester) async {
      final fake = FakeApi();
      fake.routes['GET /suggestions'] = (_) => {
        'aiConfigured': true,
        'items': [
          {...FakeApi.suggestion, 'cardId': null, 'accountId': 'a1', 'channel': 'DEBIT'},
        ],
      };
      final api = await pumpScreen(tester, const SuggestionsScreen(), api: fake);
      await tapText(tester, 'Editar');
      await tapText(tester, 'Cartão');
      await tapText(tester, 'Salvar');
      final body = api.lastBody('POST', '/transactions');
      expect(body['cardId'], 'c1');
      expect(body.containsKey('accountId'), isFalse);
    });
  });

  group('lembrar nome do estabelecimento', () {
    testWidgets('trocar o nome ao editar a sugestão pergunta e cria o vínculo', (tester) async {
      final api = await pumpScreen(tester, const SuggestionsScreen());
      await tapText(tester, 'Editar');
      await tester.enterText(find.widgetWithText(TextFormField, 'Descrição'), 'Shell da esquina');
      await tapText(tester, 'Salvar');
      expect(find.text('Lembrar este nome?'), findsOneWidget);
      await tapText(tester, 'Lembrar');
      expect(api.lastBody('POST', '/merchant-aliases'), {'rawName': 'POSTO SHELL', 'name': 'Shell da esquina'});
    });

    testWidgets('"Agora não" não cria nada', (tester) async {
      final api = await pumpScreen(tester, const SuggestionsScreen());
      await tapText(tester, 'Editar');
      await tester.enterText(find.widgetWithText(TextFormField, 'Descrição'), 'Shell da esquina');
      await tapText(tester, 'Salvar');
      await tapText(tester, 'Agora não');
      expect(api.calls('POST', '/merchant-aliases'), isEmpty);
      expect(api.calls('POST', '/suggestions/s1/accept'), hasLength(1), reason: 'o lançamento foi criado igual');
    });

    test('mesma chave da API e só pergunta quando o nome muda de verdade', () {
      expect(merchantKey('Pag*José da  Silva - Parcela 2/5'), 'PAG JOSE DA SILVA');
      expect(aliasWorthAsking('POSTO SHELL', 'Posto Shell'), isFalse);
      expect(aliasWorthAsking('POSTO SHELL', 'Shell da esquina'), isTrue);
      expect(aliasWorthAsking(null, 'x'), isFalse);
    });

    testWidgets('tela lista os nomes lembrados', (tester) async {
      await pumpScreen(tester, const MerchantAliasesScreen());
      expect(find.text('Padaria do Zé'), findsOneWidget);
      expect(find.text('Chega como: PAG*JOSEDASILVA'), findsOneWidget);
    });
  });
}
