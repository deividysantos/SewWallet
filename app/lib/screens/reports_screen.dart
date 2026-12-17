import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/common.dart';
import 'budget_report_screen.dart';
import 'cashflow_report_screen.dart';
import 'category_report_screen.dart';
import 'commitments_screen.dart';
import 'counterpart_report_screen.dart';
import 'forecast_report_screen.dart';
import 'investments_screen.dart';
import 'month_summary_screen.dart';
import 'saved_filters_screen.dart';
import 'tag_report_screen.dart';

/// Um relatório disponível na aba Relatórios.
class _ReportEntry {
  const _ReportEntry({required this.title, required this.description, required this.icon, required this.open});

  final String title;
  final String description;
  final IconData icon;
  final Future<void> Function(BuildContext) open;
}

/// Novos relatórios entram nesta lista.
final _reports = <_ReportEntry>[
  _ReportEntry(
    title: 'Resumo do mês (IA)',
    description: 'A IA conta o que mudou no mês, o que merece atenção e dá uma sugestão',
    icon: Icons.auto_awesome_outlined,
    open: MonthSummaryScreen.open,
  ),
  _ReportEntry(
    title: 'Investimentos',
    description: 'Sua carteira lida pelo Open Finance: valor atual, aplicado e cada ativo',
    icon: Icons.trending_up,
    open: InvestmentsScreen.open,
  ),
  _ReportEntry(
    title: 'Compromissos',
    description: 'Parcelas que faltam e despesas fixas, mês a mês, antes de assumir mais uma',
    icon: Icons.event_repeat_outlined,
    open: CommitmentsScreen.open,
  ),
  _ReportEntry(
    title: 'Orçamentos',
    description: 'Orçado × gasto por categoria no mês, o ritmo até hoje e os últimos meses',
    icon: Icons.savings_outlined,
    open: BudgetReportScreen.open,
  ),
  _ReportEntry(
    title: 'Por categoria',
    description: 'Quanto foi gasto (ou recebido) em cada categoria, comparado ao período anterior',
    icon: Icons.donut_large,
    open: CategoryReportScreen.open,
  ),
  _ReportEntry(
    title: 'Fluxo de caixa',
    description: 'Entradas, saídas e saldo por dia, semana ou mês',
    icon: Icons.show_chart,
    open: CashflowReportScreen.open,
  ),
  _ReportEntry(
    title: 'Fluxos de caixa paralelos',
    description: 'Um fluxo de caixa e um gráfico para cada conta selecionada, lado a lado',
    icon: Icons.stacked_line_chart,
    open: CashflowReportScreen.openParallel,
  ),
  _ReportEntry(
    title: 'Previsões',
    description: 'Previsões do mês (fixas e avulsas): quanto foi previsto, abatido e quanto ainda falta',
    icon: Icons.insights_outlined,
    open: ForecastReportScreen.open,
  ),
  _ReportEntry(
    title: 'Contrapartidas',
    description: 'Compras para outras pessoas: quanto falta receber de volta e quanto já voltou',
    icon: Icons.compare_arrows,
    open: CounterpartReportScreen.open,
  ),
  _ReportEntry(
    title: 'Por tag',
    description: 'Quanto saiu e entrou em cada tag (ex.: viagem, reforma) no mês ou no ano',
    icon: Icons.sell_outlined,
    open: TagReportScreen.open,
  ),
];

/// Aba Relatórios: lista os relatórios disponíveis.
class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Relatórios'),
        actions: [
          IconButton(
            tooltip: 'Filtros salvos',
            onPressed: () => SavedFiltersScreen.open(context),
            icon: const Icon(Icons.bookmarks_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final r in _reports)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: IconBadge(icon: r.icon, color: FinanceColors.of(context).accent, radius: 20),
                title: Text(r.title),
                subtitle: Text(r.description),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => r.open(context),
              ),
            ),
        ],
      ),
    );
  }
}
