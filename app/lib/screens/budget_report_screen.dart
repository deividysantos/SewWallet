import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/budget_bar.dart';
import '../widgets/common.dart';
import '../widgets/month_switcher.dart';
import '../widgets/stitch.dart';
import 'budgets_screen.dart';
import 'category_report_screen.dart';

/// Relatório de orçamentos: orçado × gasto no mês, o ritmo (quanto já deveria ter ido até hoje),
/// a evolução dos últimos 6 meses e o que foi gasto fora do orçamento.
class BudgetReportScreen extends StatefulWidget {
  const BudgetReportScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BudgetReportScreen()));

  @override
  State<BudgetReportScreen> createState() => _BudgetReportScreenState();
}

class _BudgetReportScreenState extends State<BudgetReportScreen> {
  DateTime _month = MonthSwitcher.current();
  late bool _forecasts = context.read<AppSettings>().includeForecasts;
  bool _counterparts = false;
  BudgetSummary? _data;
  bool _loading = true;
  String? _error;
  late final Catalog _catalog;
  int _seenRevision = -1;

  @override
  void initState() {
    super.initState();
    _catalog = context.read<Catalog>();
    _seenRevision = _catalog.revision;
    _catalog.addListener(_onCatalog);
    _load();
  }

  void _onCatalog() {
    if (_catalog.revision == _seenRevision) return;
    _seenRevision = _catalog.revision;
    _load();
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final j = await context.read<Session>().api.get(
        '/reports/budgets',
        query: {'month': apiDate(_month), 'forecasts': '$_forecasts', 'counterparts': '$_counterparts'},
      );
      if (mounted) setState(() => _data = BudgetSummary.fromJson(j as Map<String, dynamic>));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _set(VoidCallback change) {
    setState(change);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Orçamentos'),
        actions: [
          IconButton(
            tooltip: 'Definir orçamentos',
            onPressed: () => BudgetsScreen.open(context),
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SizedBox(height: 2, child: _loading ? const LinearProgressIndicator() : null),
            MonthSwitcher(month: _month, onChanged: (m) => _set(() => _month = m)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilterChip(
                    label: const Text('Previsões'),
                    selected: _forecasts,
                    onSelected: (v) => _set(() => _forecasts = v),
                  ),
                  FilterChip(
                    label: const Text('Contrapartidas'),
                    tooltip: 'Ligado: compras para outras pessoas também gastam o orçamento',
                    selected: _counterparts,
                    onSelected: (v) => _set(() => _counterparts = v),
                  ),
                ],
              ),
            ),
            if (_error != null && d == null)
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: ErrorView(message: _error!, onRetry: _load),
              )
            else if (d != null)
              ..._content(d),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BudgetSummary d) {
    final theme = Theme.of(context);
    if (d.items.isEmpty) {
      return [
        const SizedBox(height: 32),
        EmptyView(
          icon: Icons.savings_outlined,
          message: 'Nenhum orçamento definido.\nDiga quanto quer gastar por mês em cada categoria.',
          action: FilledButton.icon(
            onPressed: () => BudgetsScreen.open(context),
            icon: const Icon(Icons.add),
            label: const Text('Definir orçamentos'),
          ),
        ),
      ];
    }
    final current = d.elapsed > 0 && d.elapsed < 1;
    final pace = current ? d.elapsed : null;
    Category? category(String id) => _catalog.categories.where((c) => c.id == id).firstOrNull;
    return [
      _SummaryCard(data: d, pace: pace),
      StitchedCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Por categoria', style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
            if (current)
              Text(
                'O risco na barra é o ritmo do mês: até hoje, ${(d.elapsed * 100).round()}% do orçamento. '
                'Cheio = já pago; claro = pendente/previsto.',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 4),
            for (final r in d.items)
              BudgetTile(
                row: r,
                pace: pace,
                onTap: () => _openRow(r, category(r.categoryId)),
              ),
          ],
        ),
      ),
      if (d.history.length > 1) _HistoryChart(history: d.history, budget: d.totals.budget),
      if (d.unbudgeted.isNotEmpty)
        StitchedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Fora do orçamento',
                style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
              ),
              Text('Categorias com gasto no mês e sem orçamento. Toque para definir.', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              for (final u in d.unbudgeted)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: IconBadge(icon: categoryIcon(u.icon), color: hexColor(u.color), radius: 15),
                  title: Text(u.name),
                  trailing: Amount(u.total, style: theme.textTheme.bodyMedium),
                  onTap: u.categoryId == null || category(u.categoryId!) == null
                      ? null
                      : () => editBudget(context, category(u.categoryId!)!),
                ),
            ],
          ),
        ),
    ];
  }

  Future<void> _openRow(BudgetRow r, Category? c) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(r.name), subtitle: Text('${money(r.spent)} de ${money(r.budget)} no mês')),
            if (r.history.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _MiniHistory(history: r.history, budget: r.budget),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Mudar o orçamento'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.donut_large),
              title: const Text('Ver no relatório por categoria'),
              onTap: () => Navigator.pop(ctx, 'report'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'edit' && c != null) {
      await editBudget(context, c);
    } else if (choice == 'report') {
      await CategoryReportScreen.open(context);
    }
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data, required this.pace});
  final BudgetSummary data;
  final double? pace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final t = data.totals;
    final over = t.spent > t.budget;
    final caps = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      letterSpacing: 1.1,
      fontWeight: FontWeight.w600,
    );
    final status = over
        ? BudgetStatus.over
        : t.spent >= t.budget * 0.8
        ? BudgetStatus.warning
        : t.realized > t.expected && pace != null
        ? BudgetStatus.pace
        : BudgetStatus.ok;
    final color = budgetStatusColor(context, status);
    final counts = <BudgetStatus, int>{};
    for (final r in data.items) {
      counts[r.status] = (counts[r.status] ?? 0) + 1;
    }

    Widget stat(String label, int v, {Color? c}) => Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(), style: caps),
            const SizedBox(height: 2),
            HeroAmount(v, fontSize: 20, color: c),
          ],
        ),
      ),
    );

    return StitchedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              stat('Orçado', t.budget),
              stat('Gasto', t.spent, c: over ? colors.expense : null),
              stat(t.remaining >= 0 ? 'Resta' : 'Passou', t.remaining.abs(), c: t.remaining < 0 ? colors.expense : null),
            ],
          ),
          const SizedBox(height: 12),
          BudgetBar(budget: t.budget, spent: t.spent, realized: t.realized, color: color, pace: pace, height: 10),
          const SizedBox(height: 8),
          Text(
            [
              if (pace != null)
                'Pelo ritmo do mês, até hoje caberiam ${money(t.expected)}; já foram pagos ${money(t.realized)}.',
              if (pace != null && t.remaining > 0)
                () {
                  final daysLeft = data.to == null || data.today == null
                      ? 0
                      : data.to!.difference(data.today!).inDays + 1;
                  return daysLeft > 0 ? 'Dá ${money(t.remaining ~/ daysLeft)} por dia até o fim do mês.' : '';
                }(),
            ].where((s) => s.isNotEmpty).join(' '),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final s in BudgetStatus.values.reversed)
                if ((counts[s] ?? 0) > 0)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: CircleAvatar(radius: 5, backgroundColor: budgetStatusColor(context, s)),
                    label: Text('${counts[s]} ${budgetStatusLabel(s).toLowerCase()}'),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

String _monthShort(DateTime m) => DateFormat('MMM', 'pt_BR').format(m).replaceAll('.', '');

/// Gasto das categorias orçadas mês a mês, com a linha do orçado.
class _HistoryChart extends StatelessWidget {
  const _HistoryChart({required this.history, required this.budget});
  final List<MonthTotal> history;
  final int budget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = FinanceColors.of(context);
    final maxY = max(budget, history.map((h) => h.total).fold<int>(0, max)).toDouble();
    final labelStyle = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    return StitchedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Últimos meses', style: theme.textTheme.titleSmall?.copyWith(color: scheme.primary)),
          Text('Gasto nas categorias orçadas; a linha é o orçado de hoje.', style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: BarChart(
              BarChartData(
                maxY: maxY <= 0 ? 1 : maxY * 1.15,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                extraLinesData: ExtraLinesData(
                  horizontalLines: [
                    HorizontalLine(y: budget.toDouble(), color: scheme.onSurfaceVariant, strokeWidth: 1, dashArray: [4, 4]),
                  ],
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => scheme.inverseSurface,
                    getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                      '${monthTitle(history[group.x].month)}\n${money(history[group.x].total)} de ${money(budget)}',
                      TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                    ),
                  ),
                ),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (v, meta) => Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_monthShort(history[v.toInt()].month), style: labelStyle),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < history.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: history[i].total.toDouble(),
                          width: 22,
                          color: (history[i].total > budget ? colors.expense : colors.income).withValues(
                            alpha: i == history.length - 1 ? 1 : 0.45,
                          ),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Histórico de uma categoria em barras pequenas (no detalhe).
class _MiniHistory extends StatelessWidget {
  const _MiniHistory({required this.history, required this.budget});
  final List<MonthTotal> history;
  final int budget;

  @override
  Widget build(BuildContext context) {
    final colors = FinanceColors.of(context);
    final theme = Theme.of(context);
    final top = max(budget, history.map((h) => h.total).fold<int>(0, max));
    return SizedBox(
      height: 90,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final h in history)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: top <= 0 ? 0 : 60 * h.total / top,
                      decoration: BoxDecoration(
                        color: h.total > budget ? colors.expense : colors.income,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(_monthShort(h.month), style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
