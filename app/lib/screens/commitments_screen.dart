import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/commitments.dart';
import '../state/catalog.dart';
import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/stitch.dart';

final _monthShort = DateFormat('MMM/yy', 'pt_BR');
final _full = DateFormat('dd/MM/yyyy', 'pt_BR');

/// Compromissos: o que já está assumido nos próximos meses (parcelas que faltam e despesas fixas),
/// para ver o peso disso antes de assumir mais um.
class CommitmentsScreen extends StatefulWidget {
  const CommitmentsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CommitmentsScreen()));

  @override
  State<CommitmentsScreen> createState() => _CommitmentsScreenState();
}

class _CommitmentsScreenState extends State<CommitmentsScreen> {
  static const _horizons = [3, 6, 12];

  int _months = 6;
  CommitmentsReport? _report;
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
      final data = await context.read<Session>().api.get('/reports/commitments', query: {'months': '$_months'});
      if (mounted) setState(() => _report = CommitmentsReport.fromJson(data as Map<String, dynamic>));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Scaffold(
      appBar: AppBar(title: const Text('Compromissos')),
      body: r == null
          ? (_loading
                ? const Center(child: CircularProgressIndicator())
                : ErrorView(message: _error ?? 'Erro', onRetry: _load))
          : _content(r),
    );
  }

  Widget _content(CommitmentsReport r) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final caps = muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600);

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
      child: Text(title.toUpperCase(), style: caps),
    );

    if (r.installments.isEmpty && r.fixed.isEmpty) {
      return const EmptyView(
        icon: Icons.event_available_outlined,
        message: 'Nenhuma parcela a pagar nem despesa fixa nos próximos meses.',
      );
    }

    final maxTotal = r.months.fold<int>(0, (m, x) => x.total > m ? x.total : m);
    final installmentColor = theme.colorScheme.tertiary;
    final fixedColor = colors.accent;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          StitchedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('PARCELAS QUE FALTAM', style: caps),
                          const SizedBox(height: 2),
                          HeroAmount(r.installmentsRemaining, fontSize: 22),
                          Text('${r.installments.length} parcelamentos', style: muted),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('FIXOS POR MÊS', style: caps),
                          const SizedBox(height: 2),
                          HeroAmount(r.fixedPerMonth, fontSize: 22),
                          Text('${r.fixed.length} despesas fixas', style: muted),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Stitch(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: Text('MÊS A MÊS', style: caps)),
                    SegmentedButton<int>(
                      segments: [for (final m in _horizons) ButtonSegment(value: m, label: Text('$m m'))],
                      selected: {_months},
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      onSelectionChanged: (s) {
                        setState(() => _months = s.first);
                        _load();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final m in r.months)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(width: 56, child: Text(_monthShort.format(m.month), style: muted)),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, c) {
                              final w = maxTotal == 0 ? 0.0 : c.maxWidth * (m.total / maxTotal);
                              final inst = m.total == 0 ? 0.0 : w * (m.installments / m.total);
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Row(
                                  children: [
                                    Container(width: inst, height: 12, color: installmentColor),
                                    Container(width: w - inst, height: 12, color: fixedColor),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 92,
                          child: Align(alignment: Alignment.centerRight, child: Amount(m.total, style: theme.textTheme.bodySmall)),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 14,
                  children: [
                    for (final (c, t) in [(installmentColor, 'Parcelas'), (fixedColor, 'Fixos')])
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                          const SizedBox(width: 4),
                          Text(t, style: muted),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (r.installments.isNotEmpty) ...[
            section('Parcelamentos'),
            for (final g in r.installments) _PlanTile(plan: g),
          ],
          if (r.fixed.isNotEmpty) ...[
            section('Despesas fixas'),
            for (final f in r.fixed)
              ListTile(
                title: Text(f.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [if (f.cardName != null) f.cardName!, 'próxima ${shortDate(f.nextDate)}'].join(' · '),
                  style: muted,
                ),
                trailing: Amount(f.amount, color: colors.expense),
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Text(
              'Compras no cartão contam no vencimento da fatura. Atrasados entram no mês atual. '
              'Receitas, previsões e lançamentos avulsos não entram aqui.',
              style: muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.plan});

  final InstallmentPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final done = plan.total == null || plan.nextNumber == null ? 0 : plan.nextNumber! - 1;
    final progress = plan.total == null || plan.total == 0 ? null : (done / plan.total!).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(plan.description, style: theme.textTheme.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              Amount(plan.remainingAmount, color: colors.expense, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (plan.cardName != null) plan.cardName!,
              if (plan.total != null && plan.nextNumber != null) 'próxima: ${plan.nextNumber}/${plan.total}' else 'próxima ${shortDate(plan.nextDate)}',
              '${plan.remainingCount} × ${money(plan.amount)}',
              'até ${_full.format(plan.lastDate)}',
            ].join(' · '),
            style: muted,
          ),
          if (progress != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: progress, minHeight: 4),
            ),
          ],
        ],
      ),
    );
  }
}
