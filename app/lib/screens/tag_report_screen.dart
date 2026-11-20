import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/month_switcher.dart';
import 'tags_screen.dart';

/// Por tag: quanto saiu (e entrou) em cada tag no mês ou no ano.
class TagReportScreen extends StatefulWidget {
  const TagReportScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TagReportScreen()));

  @override
  State<TagReportScreen> createState() => _TagReportScreenState();
}

class _TagReportScreenState extends State<TagReportScreen> {
  DateTime _month = MonthSwitcher.current();
  bool _year = false;
  late final bool _forecasts = context.read<AppSettings>().includeForecasts;
  List<TagTotals>? _rows;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final from = _year ? DateTime(_month.year) : _month;
    final to = _year ? DateTime(_month.year, 12, 31) : DateTime(_month.year, _month.month + 1, 0);
    try {
      final j =
          await context.read<Session>().api.get(
                '/reports/tags',
                query: {'from': apiDate(from), 'to': apiDate(to), 'forecasts': '$_forecasts'},
              )
              as Map<String, dynamic>;
      if (mounted) {
        setState(() => _rows = [for (final t in j['tags'] as List) TagTotals.fromJson(t as Map<String, dynamic>)]);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final rows = _rows;
    final used = rows?.where((r) => r.count > 0).toList() ?? const <TagTotals>[];
    final maxExpense = used.fold<int>(0, (m, r) => r.expense > m ? r.expense : m);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Por tag'),
        actions: [
          IconButton(tooltip: 'Tags', onPressed: () => TagsScreen.open(context), icon: const Icon(Icons.sell_outlined)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SizedBox(height: 2, child: _loading ? const LinearProgressIndicator() : null),
            if (_year)
              Row(
                children: [
                  IconButton(
                    onPressed: () {
                      setState(() => _month = DateTime(_month.year - 1, _month.month));
                      _load();
                    },
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Center(child: Text('${_month.year}', style: theme.textTheme.titleLarge?.copyWith(fontSize: 20))),
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() => _month = DateTime(_month.year + 1, _month.month));
                      _load();
                    },
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              )
            else
              MonthSwitcher(
                month: _month,
                onChanged: (m) {
                  setState(() => _month = m);
                  _load();
                },
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Mês')),
                  ButtonSegment(value: true, label: Text('Ano')),
                ],
                selected: {_year},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  setState(() => _year = s.first);
                  _load();
                },
              ),
            ),
            const SizedBox(height: 8),
            if (_error != null && rows == null)
              ErrorView(message: _error!, onRetry: _load)
            else if (rows != null && rows.isEmpty)
              EmptyView(
                icon: Icons.sell_outlined,
                message: 'Nenhuma tag ainda.\nMarque lançamentos com tags (ex.: "viagem") para ver o total aqui.',
                action: FilledButton.tonal(onPressed: () => TagsScreen.open(context), child: const Text('Criar tags')),
              )
            else if (rows != null && used.isEmpty)
              const EmptyView(icon: Icons.sell_outlined, message: 'Nenhum lançamento com tag neste período.')
            else
              for (final r in used)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          IconBadge(icon: Icons.sell_outlined, color: hexColor(r.color), radius: 15),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.name, style: theme.textTheme.bodyLarge),
                                Text(
                                  r.count == 1 ? '1 lançamento' : '${r.count} lançamentos',
                                  style: theme.textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (r.expense != 0) Amount(r.expense, color: colors.expense),
                              if (r.income != 0) Amount(r.income, color: colors.income),
                            ],
                          ),
                        ],
                      ),
                      if (maxExpense > 0 && r.expense > 0) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (r.expense / maxExpense).clamp(0.0, 1.0),
                            minHeight: 4,
                            color: hexColor(r.color) ?? theme.colorScheme.tertiary,
                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'Compras no cartão contam na data da compra; estornos abatem. Para ver os lançamentos, '
                'filtre pela tag na aba Lançamentos.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
