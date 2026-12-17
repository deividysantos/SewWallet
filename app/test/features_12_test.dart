import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sewwallet/screens/commitments_screen.dart';
import 'package:sewwallet/screens/investments_screen.dart';
import 'package:sewwallet/screens/month_summary_screen.dart';
import 'package:sewwallet/screens/reports_screen.dart';
import 'package:sewwallet/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

/// Investimentos (Pluggy), compromissos (parcelas e fixos) e resumo do mês pela IA.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    SewFonts.enabled = false;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Map<String, dynamic> inv(String id, String name, String group, int current, {int? invested, String? code, String? due}) => {
    'id': id,
    'name': name,
    'code': code,
    'type': group == 'STOCK' ? 'EQUITY' : 'FIXED_INCOME',
    'subtype': group == 'STOCK' ? 'STOCK' : 'CDB',
    'group': group,
    'issuer': null,
    'institution': 'XP',
    'quantity': group == 'STOCK' ? 100 : null,
    'unitValue': group == 'STOCK' ? 1029.0 : null,
    'current': current,
    'amount': current,
    'balance': null,
    'invested': invested,
    'withdrawable': null,
    'refDate': '2026-12-15',
    'dueDate': due,
    'rateLabel': group == 'STOCK' ? null : '110% do CDI',
    'status': 'ACTIVE',
    'updatedAt': '2026-12-16T12:00:00.000Z',
  };

  Map<String, dynamic> portfolio(List<Map<String, dynamic>> items) => {
    'configured': true,
    'connections': 1,
    'summary': {
      'current': 402900,
      'invested': 380000,
      'currentWithInvested': 402900,
      'count': items.length,
      'groups': [
        {'group': 'FIXED_INCOME', 'label': 'Renda fixa', 'current': 300000, 'invested': 280000, 'currentWithInvested': 300000, 'count': 1},
        {'group': 'STOCK', 'label': 'Ações e BDRs', 'current': 102900, 'invested': 100000, 'currentWithInvested': 102900, 'count': 1},
      ],
    },
    'items': items,
    'updatedAt': '2026-12-16T12:00:00.000Z',
    'syncError': null,
  };

  testWidgets('investimentos: totais, grupos, cotação e detalhe com movimentações', (tester) async {
    final fake = FakeApi();
    final items = [
      inv(
        'i1',
        'CDB Banco X',
        'FIXED_INCOME',
        300000,
        invested: 280000,
        due: DateTime.now().add(const Duration(days: 40)).toIso8601String().substring(0, 10),
      ),
      inv('i2', 'ITAUSA PN', 'STOCK', 102900, invested: 100000, code: 'ITSA4'),
    ];
    fake.routes['GET /investments'] = (_) => portfolio(items);
    fake.routes['GET /investments/i2'] = (_) => {
      ...items[1],
      'transactions': [
        {'date': '2026-03-10', 'type': 'BUY', 'movementType': 'DEBIT', 'description': null, 'quantity': 100, 'unitValue': 980.0, 'amount': 98000},
      ],
      'transactionsError': null,
    };
    await pumpScreen(tester, const InvestmentsScreen(), api: fake);

    expect(find.text('VALOR ATUAL'), findsOneWidget);
    expect(find.textContaining('4.029,00'), findsWidgets);
    expect(find.text('RENDA FIXA · 74,5%'), findsOneWidget);
    expect(find.textContaining('110% do CDI'), findsOneWidget);
    expect(find.text('ONDE ESTÁ O DINHEIRO'), findsOneWidget, reason: 'gráfico por grupo');
    expect(find.text('2 grupos'), findsOneWidget);
    expect(find.text('VENCIMENTOS NOS PRÓXIMOS 12 MESES'), findsOneWidget);
    expect(find.textContaining('em 40 dias'), findsOneWidget);
    expect(find.textContaining('+R\$'), findsWidgets, reason: 'diferença sobre o aplicado: total e cada ativo');
    await tester.scrollUntilVisible(find.text('ITAUSA PN'), 200);
    expect(find.textContaining('100 × R\$'), findsOneWidget, reason: 'ações mostram quantidade × preço');

    await tester.ensureVisible(find.text('ITAUSA PN'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ITAUSA PN'));
    await tester.pumpAndSettle();
    expect(find.text('Compra'), findsOneWidget);
    expect(find.textContaining('100 × R\$'), findsWidgets);
  });

  testWidgets('investimentos: sem conexão, leva ao Open Finance', (tester) async {
    final fake = FakeApi();
    fake.routes['GET /investments'] = (_) => {
      ...portfolio([]),
      'connections': 0,
      'summary': {'current': 0, 'invested': 0, 'currentWithInvested': 0, 'count': 0, 'groups': []},
    };
    await pumpScreen(tester, const InvestmentsScreen(), api: fake);
    expect(find.textContaining('Conecte seu banco'), findsOneWidget);
    expect(find.text('Abrir Open Finance'), findsOneWidget);
  });

  testWidgets('compromissos: parcelamentos, fixos e mês a mês', (tester) async {
    final fake = FakeApi();
    fake.routes['GET /reports/commitments'] = (_) => {
      'today': '2026-12-16',
      'months': [
        {'month': '2026-12-01', 'installments': 30000, 'fixed': 150000, 'total': 180000},
        {'month': '2027-01-01', 'installments': 30000, 'fixed': 150000, 'total': 180000},
        {'month': '2027-02-01', 'installments': 0, 'fixed': 150000, 'total': 150000},
      ],
      'installments': [
        {
          'groupId': 'g1',
          'description': 'Notebook',
          'cardId': 'c1',
          'cardName': 'Nubank',
          'amount': 30000,
          'nextNumber': 2,
          'total': 4,
          'remainingCount': 3,
          'remainingAmount': 90000,
          'nextDate': '2026-12-20',
          'lastDate': '2027-02-20',
        },
      ],
      'fixed': [
        {'recurrenceId': 'r1', 'description': 'Aluguel', 'cardId': null, 'cardName': null, 'amount': 150000, 'nextDate': '2026-12-20'},
      ],
      'totals': {'installmentsRemaining': 90000, 'fixedPerMonth': 150000},
    };
    final api = await pumpScreen(tester, const CommitmentsScreen(), api: fake);
    expect(api.calls('GET', '/reports/commitments').last.url.queryParameters['months'], '6');
    expect(find.text('PARCELAS QUE FALTAM'), findsOneWidget);
    expect(find.text('Notebook'), findsOneWidget);
    expect(find.textContaining('próxima: 2/4'), findsOneWidget);
    expect(find.textContaining('3 × R\$'), findsOneWidget);
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.textContaining('dez./26'), findsOneWidget);

    await tester.tap(find.text('12 m'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/reports/commitments').last.url.queryParameters['months'], '12');
  });

  testWidgets('resumo do mês: gera pela IA e mostra o texto', (tester) async {
    final fake = FakeApi();
    fake.routes['POST /reports/summary'] = (_) => {
      'month': '2026-12-01',
      'generatedAt': '2026-12-16T12:00:00.000Z',
      'headline': 'Dezembro está no azul, com R\$ 2.000,00 de sobra prevista.',
      'highlights': ['Mercado subiu 33% sobre o mês anterior'],
      'attention': ['O orçamento de Mercado estourou'],
      'tip': 'Reveja as compras de supermercado antes do fim do mês.',
    };
    final api = await pumpScreen(tester, const MonthSummaryScreen(), api: fake);
    expect(find.text('Gerar resumo'), findsOneWidget);

    await tester.tap(find.text('Gerar resumo'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/reports/summary'), hasLength(1));
    expect(find.textContaining('Dezembro está no azul'), findsOneWidget);
    expect(find.text('Mercado subiu 33% sobre o mês anterior'), findsOneWidget);
    expect(find.text('O orçamento de Mercado estourou'), findsOneWidget);
    expect(find.textContaining('Reveja as compras'), findsOneWidget);
    expect(find.text('Gerar de novo'), findsOneWidget);
  });

  testWidgets('relatórios: lista as três novidades', (tester) async {
    await pumpScreen(tester, const ReportsScreen());
    expect(find.text('Resumo do mês (IA)'), findsOneWidget);
    expect(find.text('Investimentos'), findsOneWidget);
    expect(find.text('Compromissos'), findsOneWidget);
  });
}
