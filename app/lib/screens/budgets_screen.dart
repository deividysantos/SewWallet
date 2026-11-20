import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/session.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/money_field.dart';

/// Orçamento mensal de cada categoria de despesa (o mesmo valor todo mês).
class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BudgetsScreen()));

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final theme = Theme.of(context);
    final categories = catalog.categories.where((c) => !c.isIncome).toList()
      ..sort((a, b) {
        final ha = catalog.budgets.containsKey(a.id) ? 0 : 1;
        final hb = catalog.budgets.containsKey(b.id) ? 0 : 1;
        return ha != hb ? ha - hb : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final total = catalog.budgets.values.fold<int>(0, (s, v) => s + v);

    return Scaffold(
      appBar: AppBar(title: const Text('Orçamentos')),
      body: categories.isEmpty
          ? const EmptyView(icon: Icons.savings_outlined, message: 'Cadastre categorias de despesa primeiro.')
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'Quanto você quer gastar por mês em cada categoria. Compras no cartão contam na data da '
                    'compra. Toque para definir ou mudar.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (total > 0)
                  ListTile(
                    title: const Text('Total orçado por mês'),
                    trailing: Amount(total, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                const Divider(),
                for (final c in categories)
                  ListTile(
                    leading: IconBadge(icon: categoryIcon(c.icon), color: hexColor(c.color)),
                    title: Text(c.name),
                    trailing: catalog.budgets[c.id] == null
                        ? Text('sem orçamento', style: theme.textTheme.labelMedium)
                        : Amount(catalog.budgets[c.id]!, style: theme.textTheme.bodyLarge),
                    onTap: () => editBudget(context, c),
                  ),
              ],
            ),
    );
  }
}

/// Define (ou remove) o orçamento mensal de uma categoria de despesa. Retorna true se mudou.
Future<bool> editBudget(BuildContext context, Category category) async {
  final catalog = context.read<Catalog>();
  final current = catalog.budgets[category.id];
  final controller = TextEditingController(text: current == null ? '' : centsToText(current));
  final result = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Orçamento: ${category.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoneyField(controller: controller, label: 'Por mês', autofocus: true),
          const SizedBox(height: 8),
          Text('Vale para todos os meses.', style: Theme.of(ctx).textTheme.bodySmall),
        ],
      ),
      actions: [
        if (current != null)
          TextButton(
            onPressed: () => Navigator.pop(ctx, 0),
            style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
            child: const Text('Remover'),
          ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, textToCents(controller.text)), child: const Text('Salvar')),
      ],
    ),
  );
  controller.dispose();
  if (result == null || !context.mounted) return false;
  final api = context.read<Session>().api;
  try {
    if (result <= 0) {
      if (current == null) return false;
      await api.delete('/budgets/${category.id}');
    } else {
      await api.put('/budgets/${category.id}', {'amount': result});
    }
    await catalog.refresh();
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, e.toString());
    return false;
  }
}
