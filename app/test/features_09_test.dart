import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/models/ledger.dart';
import 'package:sewwallet/screens/budget_report_screen.dart';
import 'package:sewwallet/screens/reports_screen.dart';
import 'package:sewwallet/screens/transaction_form.dart';
import 'package:sewwallet/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

/// Novidades da 0.9: tags, orçamentos e relatórios novos.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SharedPreferences.setMockInitialValues({});
    SewFonts.enabled = false;
  });

  testWidgets('novo lançamento envia as tags marcadas', (tester) async {
    final api = await pumpScreen(tester, launcher((ctx) => TransactionForm.open(ctx, type: TxType.expense)));
    await tapText(tester, 'abrir');

    await tester.enterText(field('Valor'), '9900');
    await tester.enterText(field('Descrição'), 'Hotel');
    // Tira o foco do campo antes: senão a animação dele puxa a rolagem de volta.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tapText(tester, 'viagem');
    await tapText(tester, 'Salvar');

    final body = api.lastBody('POST', '/transactions');
    expect(body['tagIds'], ['g1']);
  });

  testWidgets('relatório de orçamentos: estourado, ritmo e fora do orçamento', (tester) async {
    await pumpScreen(tester, launcher((ctx) => BudgetReportScreen.open(ctx)));
    await tapText(tester, 'abrir');

    expect(find.textContaining('Estourou · 110%', findRichText: true), findsOneWidget);
    expect(find.textContaining('passou'), findsWidgets);
    expect(find.text('Compras'), findsOneWidget);
    expect(find.textContaining('ritmo do mês'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Fora do orçamento'), 200);
    expect(find.text('Sem categoria'), findsOneWidget);
  });

  testWidgets('relatórios lista orçamentos e por tag', (tester) async {
    await pumpScreen(tester, const ReportsScreen());
    expect(find.text('Orçamentos'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Por tag'), 200);
    expect(find.text('Por tag'), findsOneWidget);
  });

  test('lê as tags do lançamento', () {
    final t = TxItem.fromJson({
      'id': 't1',
      'type': 'EXPENSE',
      'status': 'PAID',
      'description': 'Hotel',
      'amount': 100,
      'date': '2026-11-19',
      'tags': [
        {'id': 'g1', 'name': 'viagem', 'color': '#1E88E5'},
      ],
    });
    expect(t.tags.single.name, 'viagem');
  });
}

Finder field(String label) => find.widgetWithText(TextFormField, label);
