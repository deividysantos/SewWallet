import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/session.dart';
import '../widgets/common.dart';

/// Nomes de estabelecimentos lembrados: o nome estranho que vem do banco → o nome escolhido.
class MerchantAliasesScreen extends StatefulWidget {
  const MerchantAliasesScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MerchantAliasesScreen()));

  @override
  State<MerchantAliasesScreen> createState() => _MerchantAliasesScreenState();
}

class _MerchantAliasesScreenState extends State<MerchantAliasesScreen> {
  List<Map<String, dynamic>>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final j = await context.read<Session>().api.get('/merchant-aliases') as List;
      if (!mounted) return;
      setState(() {
        _items = [for (final x in j) x as Map<String, dynamic>];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _rename(Map<String, dynamic> a) async {
    final ctrl = TextEditingController(text: a['name'] as String);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nome a usar'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Quando chegar "${a['rawName']}"', style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Nome'),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Salvar')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      await context.read<Session>().api.put('/merchant-aliases/${a['id']}', {'name': name.trim()});
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    }
  }

  Future<void> _delete(Map<String, dynamic> a) async {
    final ok = await confirm(
      context,
      title: 'Esquecer este nome?',
      message: '"${a['rawName']}" volta a chegar com o nome do banco. Os lançamentos já feitos não mudam.',
      confirmLabel: 'Esquecer',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await context.read<Session>().api.delete('/merchant-aliases/${a['id']}');
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Nomes de estabelecimentos')),
      body: _error != null && items == null
          ? ErrorView(message: _error!, onRetry: _load)
          : items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const EmptyView(
              icon: Icons.link_off,
              message:
                  'Nenhum nome lembrado. Ao trocar o nome de um lançamento que veio de uma notificação '
                  'ou de um OFX, o app pergunta se deve lembrar.',
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                for (final a in items)
                  ListTile(
                    leading: const Icon(Icons.storefront_outlined),
                    title: Text(a['name'] as String),
                    subtitle: Text(
                      'Chega como: ${a['rawName']}',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    onTap: () => _rename(a),
                    trailing: IconButton(
                      tooltip: 'Esquecer',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(a),
                    ),
                  ),
              ],
            ),
    );
  }
}
