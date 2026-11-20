import 'package:flutter/material.dart';

import '../models/ledger.dart';
import '../theme.dart';
import '../util/format.dart';
import 'common.dart';

Color budgetStatusColor(BuildContext context, BudgetStatus s) {
  final colors = FinanceColors.of(context);
  return switch (s) {
    BudgetStatus.over => colors.expense,
    BudgetStatus.warning => colors.warning,
    BudgetStatus.pace => colors.accent,
    BudgetStatus.ok => colors.income,
  };
}

String budgetStatusLabel(BudgetStatus s) => switch (s) {
  BudgetStatus.over => 'Estourou',
  BudgetStatus.warning => 'Quase no limite',
  BudgetStatus.pace => 'Acima do ritmo',
  BudgetStatus.ok => 'No ritmo',
};

/// Barra de orçamento: realizado (cheio), previsto (claro) e um risco no "ritmo do mês"
/// (quanto já deveria ter sido gasto até hoje).
class BudgetBar extends StatelessWidget {
  const BudgetBar({
    super.key,
    required this.budget,
    required this.spent,
    required this.realized,
    required this.color,
    this.pace,
    this.height = 8,
  });

  final int budget;
  final int spent;
  final int realized;
  final Color color;

  /// 0 a 1; null = sem marca (mês passado ou futuro).
  final double? pace;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    double frac(int v) => budget <= 0 ? (v > 0 ? 1 : 0) : (v / budget).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return SizedBox(
          height: height + 4,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: height,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              ),
              Container(
                width: w * frac(spent),
                height: height,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              ),
              Container(
                width: w * frac(realized),
                height: height,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2)),
              ),
              if (pace != null && pace! > 0 && pace! < 1)
                Positioned(
                  left: (w * pace!).clamp(0, w - 2),
                  top: 0,
                  bottom: 0,
                  child: Container(width: 2, color: scheme.onSurface.withValues(alpha: 0.7)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Uma linha de orçamento: categoria, gasto × orçado, barra e situação.
class BudgetTile extends StatelessWidget {
  const BudgetTile({super.key, required this.row, this.pace, this.onTap, this.dense = false});

  final BudgetRow row;
  final double? pace;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final statusColor = budgetStatusColor(context, row.status);
    final left = row.remaining >= 0 ? 'resta ${money(row.remaining)}' : 'passou ${money(-row.remaining)}';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: dense ? 5 : 8),
        child: Row(
          children: [
            IconBadge(icon: categoryIcon(row.icon), color: hexColor(row.color), radius: dense ? 15 : 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(row.name, style: theme.textTheme.bodyMedium, overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 8),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: money(row.spent),
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            TextSpan(text: ' / ${money(row.budget)}', style: muted),
                          ],
                        ),
                        style: SewFonts.mono(theme.textTheme.bodySmall),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  BudgetBar(
                    budget: row.budget,
                    spent: row.spent,
                    realized: row.realized,
                    color: statusColor,
                    pace: pace,
                    height: dense ? 6 : 8,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: budgetStatusLabel(row.status),
                                style: TextStyle(color: statusColor, fontWeight: FontWeight.w600),
                              ),
                              TextSpan(text: ' · ${(row.ratio * 100).round()}%'),
                            ],
                          ),
                          style: muted,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(left, style: muted, maxLines: 1),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
