import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/investments.dart';
import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/stitch.dart';
import 'open_finance_screen.dart';

final _qty = NumberFormat('#,##0.####', 'pt_BR');
final _pct = NumberFormat('0.0', 'pt_BR');
final _full = DateFormat('dd/MM/yyyy', 'pt_BR');
final _stamp = DateFormat("dd/MM 'às' HH:mm", 'pt_BR');

/// Preço unitário (centavos com casas decimais) em reais.
String unitPrice(double cents) => money(cents.round());

/// Investimentos lidos pelo Open Finance (Pluggy): o que o banco ou a corretora informa.
class InvestmentsScreen extends StatefulWidget {
  const InvestmentsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvestmentsScreen()));

  @override
  State<InvestmentsScreen> createState() => _InvestmentsScreenState();
}

class _InvestmentsScreenState extends State<InvestmentsScreen> {
  Portfolio? _portfolio;
  bool _loading = true;
  bool _syncing = false;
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
    try {
      final data = await context.read<Session>().api.get('/investments');
      if (mounted) setState(() => _portfolio = Portfolio.fromJson(data as Map<String, dynamic>));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Pede à Pluggy as posições de novo.
  Future<void> _sync() async {
    setState(() => _syncing = true);
    try {
      final data = await context.read<Session>().api.post('/investments/sync', null, null, const Duration(seconds: 60));
      final p = Portfolio.fromJson(data as Map<String, dynamic>);
      if (!mounted) return;
      setState(() => _portfolio = p);
      showSnack(context, p.syncError ?? 'Investimentos atualizados');
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _portfolio;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Investimentos'),
        actions: [
          if (_syncing)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            IconButton(
              tooltip: 'Atualizar pela Pluggy',
              onPressed: p == null ? null : _sync,
              icon: const Icon(Icons.sync),
            ),
        ],
      ),
      body: _body(p),
    );
  }

  Widget _body(Portfolio? p) {
    if (p == null) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      return ErrorView(message: _error ?? 'Erro', onRetry: _load);
    }
    if (!p.configured || p.connections == 0) {
      return EmptyView(
        icon: Icons.account_balance_outlined,
        message: !p.configured
            ? 'O Open Finance não está configurado no servidor.'
            : 'Conecte seu banco ou corretora (Meu Pluggy) para ver os investimentos aqui.',
        action: p.configured
            ? FilledButton.tonal(onPressed: () => OpenFinanceScreen.open(context), child: const Text('Abrir Open Finance'))
            : null,
      );
    }
    if (p.items.isEmpty) {
      return EmptyView(
        icon: Icons.trending_up,
        message: p.syncError ?? 'Nenhum investimento encontrado nas conexões. Se você tem, toque em atualizar.',
        action: FilledButton.tonal(onPressed: _syncing ? null : _sync, child: const Text('Atualizar agora')),
      );
    }
    return RefreshIndicator(
      onRefresh: _sync,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _SummaryCard(portfolio: p),
          if (p.groups.length > 1) _AllocationCard(portfolio: p),
          _MaturitiesCard(items: p.items),
          for (final g in p.groups) ..._groupSection(p, g),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Text(
              'Valores informados pela instituição via Open Finance'
              '${p.updatedAt == null ? '' : ' · lidos em ${_stamp.format(p.updatedAt!)}'}. '
              'Cada banco ou corretora preenche o que tem: o que não vier aparece sem valor.',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _groupSection(Portfolio p, InvestmentGroupTotal g) {
    final theme = Theme.of(context);
    final share = p.current > 0 ? g.current / p.current * 100 : 0;
    final color = groupColor(context, g.group);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
        child: Row(
          children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${g.label.toUpperCase()} · ${_pct.format(share)}%',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Amount(g.current, style: theme.textTheme.labelLarge),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: (share / 100).clamp(0.0, 1.0).toDouble(),
            minHeight: 3,
            color: color,
            backgroundColor: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
      ),
      for (final i in p.items.where((i) => i.group == g.group)) _InvestmentTile(item: i),
    ];
  }
}

/// Cor de cada grupo (gráfico, legenda e cabeçalhos), com tons que funcionam no claro e no escuro.
Color groupColor(BuildContext context, String group) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (group) {
    'FIXED_INCOME' => dark ? SewPalette.petroleoClaro : SewPalette.petroleo,
    'TREASURY' => dark ? SewPalette.musgoClaro : SewPalette.musgo,
    'STOCK' => dark ? SewPalette.cobreClaro : SewPalette.cobre,
    'FII' => dark ? SewPalette.mostardaClara : SewPalette.mostarda,
    'ETF' => dark ? SewPalette.tijoloClaro : SewPalette.tijolo,
    'FUND' => Theme.of(context).colorScheme.tertiary,
    'PENSION' => Theme.of(context).colorScheme.primary,
    _ => dark ? SewPalette.gizEscuroForte : SewPalette.gizForte,
  };
}

/// Divisão da carteira por grupo: rosca (toque numa fatia para destacar) e legenda.
class _AllocationCard extends StatefulWidget {
  const _AllocationCard({required this.portfolio});

  final Portfolio portfolio;

  @override
  State<_AllocationCard> createState() => _AllocationCardState();
}

class _AllocationCardState extends State<_AllocationCard> {
  int? _touched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = widget.portfolio;
    final groups = p.groups.where((g) => g.current > 0).toList();
    if (groups.length < 2) return const SizedBox.shrink();
    final focus = _touched != null && _touched! < groups.length ? groups[_touched!] : null;
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    String share(InvestmentGroupTotal g) => '${_pct.format(p.current > 0 ? g.current / p.current * 100 : 0)}%';

    return StitchedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'ONDE ESTÁ O DINHEIRO',
            style: muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600),
          ),
          SizedBox(
            height: 190,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    startDegreeOffset: -90,
                    sectionsSpace: 2,
                    centerSpaceRadius: 56,
                    pieTouchData: PieTouchData(
                      touchCallback: (event, response) {
                        if (event is! FlTapUpEvent) return;
                        final i = response?.touchedSection?.touchedSectionIndex;
                        setState(() => _touched = i == null || i < 0 || i == _touched ? null : i);
                      },
                    ),
                    sections: [
                      for (var i = 0; i < groups.length; i++)
                        PieChartSectionData(
                          value: groups[i].current.toDouble(),
                          color: groupColor(context, groups[i].group),
                          radius: _touched == i ? 34 : 26,
                          showTitle: false,
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        focus?.label ?? '${groups.length} grupos',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                      if (focus != null) ...[
                        FittedBox(
                          child: Text(
                            share(focus),
                            style: SewFonts.mono(theme.textTheme.titleMedium).copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        FittedBox(child: Amount(focus.current, style: theme.textTheme.labelSmall)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < groups.length; i++)
            InkWell(
              onTap: () => setState(() => _touched = _touched == i ? null : i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: groupColor(context, groups[i].group), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(groups[i].label, style: theme.textTheme.bodySmall)),
                    Text(share(groups[i]), style: muted),
                    const SizedBox(width: 10),
                    Amount(groups[i].current, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Renda fixa e fundos que vencem nos próximos 12 meses (o dinheiro que volta para a conta).
class _MaturitiesCard extends StatelessWidget {
  const _MaturitiesCard({required this.items});

  final List<Investment> items;

  static String _when(int days) {
    if (days < 0) return 'venceu';
    if (days == 0) return 'vence hoje';
    if (days == 1) return 'amanhã';
    if (days < 60) return 'em $days dias';
    return 'em ${(days / 30).round()} meses';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final upcoming =
        items.where((i) {
            final d = i.daysToDue(now);
            return d != null && d <= 365;
          }).toList()
          ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
    if (upcoming.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final shown = upcoming.take(5).toList();
    final total = upcoming.fold<int>(0, (s, i) => s + i.current);

    return StitchedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'VENCIMENTOS NOS PRÓXIMOS 12 MESES',
                  style: muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(Icons.event_outlined, size: 16, color: colors.accent),
            ],
          ),
          const SizedBox(height: 8),
          for (final i in shown)
            InkWell(
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => InvestmentDetailScreen(item: i))),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(i.name, style: theme.textTheme.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text('${_full.format(i.dueDate!)} · ${_when(i.daysToDue(now)!)}', style: muted),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Amount(i.current, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          if (upcoming.length > shown.length)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('e mais ${upcoming.length - shown.length} · total ${money(total)}', style: muted),
            ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.portfolio});

  final Portfolio portfolio;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final p = portfolio;
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final caps = muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600);
    final hasInvested = p.invested > 0;
    final gain = p.gain;
    final ratio = p.gainRatio;

    return StitchedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('VALOR ATUAL', style: caps),
          const SizedBox(height: 2),
          HeroAmount(p.current),
          Text('${p.items.length} ${p.items.length == 1 ? 'investimento' : 'investimentos'}', style: muted),
          if (hasInvested) ...[
            const SizedBox(height: 14),
            const Stitch(),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('APLICADO', style: caps),
                      const SizedBox(height: 4),
                      Amount(p.invested, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('DIFERENÇA', style: caps),
                      const SizedBox(height: 4),
                      Text(
                        '${gain >= 0 ? '+' : '−'}${money(gain.abs())}'
                        '${ratio == null ? '' : ' (${_pct.format(ratio * 100)}%)'}',
                        style: SewFonts.mono(
                          theme.textTheme.bodyMedium,
                        ).copyWith(color: gain >= 0 ? colors.income : colors.expense, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!p.investedComplete) ...[
              const SizedBox(height: 6),
              Text('Só dos investimentos em que a instituição informa quanto foi aplicado.', style: muted),
            ],
          ],
        ],
      ),
    );
  }
}

class _InvestmentTile extends StatelessWidget {
  const _InvestmentTile({required this.item});

  final Investment item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parts = <String>[
      if (item.code != null && item.group != 'FUND') item.code!,
      item.institution,
      ?item.rateLabel,
      if (item.dueDate != null) 'vence ${_full.format(item.dueDate!)}',
    ];
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InvestmentDetailScreen(item: item))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name, style: theme.textTheme.bodyLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    parts.join(' · '),
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Amount(item.current, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (item.gain != null)
                  Text(
                    '${item.gain! >= 0 ? '+' : '−'}${money(item.gain!.abs())}'
                    '${item.gainRatio == null ? '' : ' (${_pct.format(item.gainRatio! * 100)}%)'}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: item.gain! >= 0 ? FinanceColors.of(context).income : FinanceColors.of(context).expense,
                    ),
                  ),
                if (item.hasQuote)
                  Text(
                    '${_qty.format(item.quantity)} × ${unitPrice(item.unitValue!)}',
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Todos os campos de um investimento e as movimentações (compras, vendas, resgates).
class InvestmentDetailScreen extends StatefulWidget {
  const InvestmentDetailScreen({super.key, required this.item});

  final Investment item;

  @override
  State<InvestmentDetailScreen> createState() => _InvestmentDetailScreenState();
}

class _InvestmentDetailScreenState extends State<InvestmentDetailScreen> {
  InvestmentDetail? _detail;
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
    try {
      final data = await context.read<Session>().api.get('/investments/${widget.item.id}');
      if (mounted) setState(() => _detail = InvestmentDetail.fromJson(data as Map<String, dynamic>));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _movementName(InvestmentMovement m) {
    final t = switch (m.type) {
      'BUY' => 'Compra',
      'SELL' => 'Venda',
      'TAX' => 'Imposto',
      'TRANSFER' => 'Transferência',
      final other? => other,
      null => m.movementType == 'CREDIT' ? 'Entrada' : (m.movementType == 'DEBIT' ? 'Saída' : 'Movimentação'),
    };
    return t;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final i = widget.item;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    Widget row(String label, String? value) => value == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: Text(label, style: muted)),
                Expanded(flex: 5, child: Text(value, textAlign: TextAlign.end)),
              ],
            ),
          );

    final gain = i.gain;
    return Scaffold(
      appBar: AppBar(title: Text(i.name, overflow: TextOverflow.ellipsis)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          StitchedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VALOR ATUAL',
                  style: theme.textTheme.labelSmall?.copyWith(
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                HeroAmount(i.current),
                if (gain != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Aplicado ${money(i.invested!)} · ${gain >= 0 ? '+' : '−'}${money(gain.abs())}',
                    style: theme.textTheme.bodySmall?.copyWith(color: gain >= 0 ? colors.income : colors.expense),
                  ),
                ],
                const SizedBox(height: 12),
                const Stitch(),
                const SizedBox(height: 8),
                row('Instituição', i.institution),
                row('Código', i.code),
                row('Emissor', i.issuer),
                row('Tipo', [_typeName(i.type), if (i.subtype != null) i.subtype!].join(' · ')),
                row('Remuneração', i.rateLabel),
                row('Quantidade', i.quantity == null ? null : _qty.format(i.quantity)),
                row('Preço', i.unitValue == null ? null : unitPrice(i.unitValue!)),
                row('Valor bruto', i.amount == null ? null : money(i.amount!)),
                row('Saldo líquido', i.balance == null ? null : money(i.balance!)),
                row('Disponível para resgate', i.withdrawable == null ? null : money(i.withdrawable!)),
                row('Vencimento', i.dueDate == null ? null : _full.format(i.dueDate!)),
                row('Valores de', i.refDate == null ? null : _full.format(i.refDate!)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              'MOVIMENTAÇÕES',
              style: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 1.1,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (_loading)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: muted))
          else ...[
            if (_detail!.movementsError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text('Não foi possível ler as movimentações: ${_detail!.movementsError}', style: muted),
              )
            else if (_detail!.movements.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text('A instituição não informou movimentações.', style: muted),
              ),
            for (final m in _detail!.movements)
              ListTile(
                dense: true,
                title: Text(_movementName(m)),
                subtitle: Text(
                  [
                    if (m.date != null) _full.format(m.date!),
                    if (m.quantity != null && m.unitValue != null) '${_qty.format(m.quantity)} × ${unitPrice(m.unitValue!)}',
                    ?m.description,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: m.amount == null ? null : Amount(m.amount!, style: theme.textTheme.bodyMedium),
              ),
          ],
        ],
      ),
    );
  }

  static String _typeName(String t) => switch (t) {
    'FIXED_INCOME' => 'Renda fixa',
    'EQUITY' => 'Renda variável',
    'MUTUAL_FUND' => 'Fundo',
    'SECURITY' => 'Previdência',
    'ETF' => 'ETF',
    'COE' => 'COE',
    _ => t,
  };
}
