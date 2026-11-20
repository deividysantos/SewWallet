import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/screens/splash_screen.dart';
import 'package:sewwallet/screens/transactions_screen.dart';
import 'package:sewwallet/state/settings.dart';
import 'package:sewwallet/theme.dart';
import 'package:sewwallet/util/format.dart';
import 'package:sewwallet/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

/// Novidades da 0.10: filtros favoritos, mais ícones e cores, splash.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SewFonts.enabled = false;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  String? lastAccounts(FakeApi api) => api.calls('GET', '/transactions').last.url.queryParameters['accountIds'];

  testWidgets('favorito padrão abre aplicado; tocar de novo limpa', (tester) async {
    final settings = AppSettings()
      ..filterFavorites = [
        const FilterFavorite(id: 'f1', name: 'Só Nubank', accountIds: {'a1'}, isDefault: true),
        const FilterFavorite(id: 'f2', name: 'Só Itaú', accountIds: {'a2'}),
      ];
    final api = await pumpScreen(tester, const TransactionsScreen(), settings: settings);
    expect(lastAccounts(api), 'a1');
    expect(find.text('Só Nubank'), findsOneWidget);

    await tapText(tester, 'Só Itaú');
    expect(lastAccounts(api), 'a2');

    await tapText(tester, 'Só Itaú');
    expect(lastAccounts(api) ?? '', '', reason: 'desmarcar o favorito volta ao filtro limpo');
  });

  testWidgets('salva os filtros como favorito pelo filtro', (tester) async {
    final settings = AppSettings();
    final api = await pumpScreen(tester, const TransactionsScreen(), settings: settings);

    await tester.tap(find.byTooltip('Filtros'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Itaú');
    await tester.tap(find.byTooltip('Aplicar e salvar como favorito'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nome'), 'Conta do Itaú');
    await tapText(tester, 'Salvar');

    expect(lastAccounts(api), 'a2');
    expect(settings.filterFavorites.single.name, 'Conta do Itaú');
    expect(settings.filterFavorites.single.accountIds, {'a2'});
    expect(find.text('Conta do Itaú'), findsOneWidget, reason: 'aparece na barra de favoritos');

    final again = AppSettings();
    await again.restore();
    expect(again.filterFavorites.single.name, 'Conta do Itaú', reason: 'fica salvo no aparelho');
  });

  test('favorito: só um padrão por vez', () async {
    final s = AppSettings();
    await s.saveFilterFavorite(const FilterFavorite(id: 'a', name: 'A', isDefault: true));
    await s.saveFilterFavorite(const FilterFavorite(id: 'b', name: 'B', isDefault: true));
    expect(s.defaultFilter?.id, 'b');
    expect(s.filterFavorites.where((f) => f.isDefault), hasLength(1));
    await s.removeFilterFavorite('b');
    expect(s.defaultFilter, isNull);
  });

  test('ícones: os nomes antigos continuam valendo e não há repetidos', () {
    for (final n in ['payments', 'restaurant', 'shopping_bag', 'pets', 'label', 'sell', 'more_horiz']) {
      expect(categoryIconNames, contains(n));
    }
    expect(categoryIconNames.toSet(), hasLength(categoryIconNames.length));
    expect(categoryIconNames.length, greaterThan(100));
    expect(swatches.toSet(), hasLength(swatches.length));
    expect(swatches.first, '#820AD1', reason: 'padrão de contas e categorias');
  });

  testWidgets('cor personalizada pelo código', (tester) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, set) => ColorChoice(value: picked, onChanged: (c) => set(() => picked = c)),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Outra cor…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Código'), '#123abc');
    await tester.tap(find.text('Usar'));
    await tester.pumpAndSettle();
    expect(picked, '#123ABC');
    expect(find.byTooltip('#123ABC'), findsOneWidget, reason: 'a cor fora da paleta aparece marcada');
  });

  testWidgets('splash mostra a marca e depois o app', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashGate(child: Text('app aberto'))));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('SewWallet'), findsOneWidget);
    expect(find.text('app aberto'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('app aberto'), findsOneWidget);
    expect(find.text('SewWallet'), findsNothing);
  });
}
