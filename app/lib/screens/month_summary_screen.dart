import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/stitch.dart';

/// Resumo do mês escrito pela IA, a partir dos mesmos números do Início.
class MonthSummary {
  const MonthSummary({required this.headline, required this.highlights, required this.attention, required this.tip});

  factory MonthSummary.fromJson(Map<String, dynamic> j) => MonthSummary(
    headline: j['headline'] as String,
    highlights: [for (final x in j['highlights'] as List? ?? []) x as String],
    attention: [for (final x in j['attention'] as List? ?? []) x as String],
    tip: j['tip'] as String?,
  );

  final String headline;
  final List<String> highlights;
  final List<String> attention;
  final String? tip;
}

class MonthSummaryScreen extends StatefulWidget {
  const MonthSummaryScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MonthSummaryScreen()));

  @override
  State<MonthSummaryScreen> createState() => _MonthSummaryScreenState();
}

class _MonthSummaryScreenState extends State<MonthSummaryScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  /// Resumos já gerados nesta tela (por mês), para não chamar a IA de novo ao voltar ao mês.
  final _cache = <String, MonthSummary>{};
  bool _loading = false;
  String? _error;

  String get _key => apiDate(_month);
  MonthSummary? get _summary => _cache[_key];

  void _shift(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _error = null;
    });
  }

  Future<void> _generate() async {
    final key = _key;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // A IA pode levar alguns segundos.
      final data = await context.read<Session>().api.post(
        '/reports/summary',
        {'month': key},
        null,
        const Duration(seconds: 60),
      );
      if (mounted) setState(() => _cache[key] = MonthSummary.fromJson(data as Map<String, dynamic>));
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
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final caps = muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600);
    final s = _summary;

    Widget bullets(String title, List<String> items, IconData icon, Color color) => items.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: caps),
                const SizedBox(height: 6),
                for (final t in items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: color)),
                        const SizedBox(width: 10),
                        Expanded(child: Text(t, style: theme.textTheme.bodyMedium)),
                      ],
                    ),
                  ),
              ],
            ),
          );

    return Scaffold(
      appBar: AppBar(title: const Text('Resumo do mês')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Mês anterior',
                  onPressed: _loading ? null : () => _shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(monthTitle(_month), style: theme.textTheme.titleMedium),
                IconButton(
                  tooltip: 'Próximo mês',
                  onPressed: _loading ? null : () => _shift(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          if (s == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
              child: Column(
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 44, color: colors.accent),
                  const SizedBox(height: 12),
                  Text(
                    'A IA lê os números do mês (receitas, despesas, categorias, orçamentos, faturas e '
                    'compromissos) e escreve o que mudou e o que merece atenção.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _loading ? null : _generate,
                    icon: _loading
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_awesome),
                    label: Text(_loading ? 'Escrevendo…' : 'Gerar resumo'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error)),
                  ],
                ],
              ),
            )
          else ...[
            StitchedCard(
              child: Text(s.headline, style: theme.textTheme.titleMedium?.copyWith(height: 1.35)),
            ),
            bullets('O que aconteceu', s.highlights, Icons.insights_outlined, theme.colorScheme.tertiary),
            bullets('Atenção', s.attention, Icons.warning_amber_rounded, colors.warning),
            if (s.tip != null) bullets('Sugestão', [s.tip!], Icons.lightbulb_outline, colors.accent),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _generate,
                    icon: _loading
                        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 18),
                    label: Text(_loading ? 'Escrevendo…' : 'Gerar de novo'),
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                'Texto escrito por IA com base nos seus números. Confira os valores nas telas do app '
                'antes de decidir algo.',
                style: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
