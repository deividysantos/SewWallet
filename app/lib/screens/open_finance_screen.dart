import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/catalog.dart';
import '../state/session.dart';
import '../util/format.dart';
import '../widgets/common.dart';

/// Conta ou cartão do banco lido pela Pluggy.
class OfAccount {
  OfAccount.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      type = j['type'] as String,
      name = j['name'] as String,
      number = j['number'] as String?,
      accountId = j['accountId'] as String?,
      cardId = j['cardId'] as String?,
      syncFrom = DateTime.parse(j['syncFrom'] as String),
      lastSyncAt = j['lastSyncAt'] == null ? null : DateTime.parse(j['lastSyncAt'] as String).toLocal();

  final String id;
  final String type;
  final String name;
  final String? number;
  final String? accountId;
  final String? cardId;
  final DateTime syncFrom;
  final DateTime? lastSyncAt;

  bool get isCard => type == 'CREDIT';
  bool get linked => accountId != null || cardId != null;
}

/// Conexão de um banco na Pluggy.
class OfItem {
  OfItem.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      itemId = j['itemId'] as String,
      name = j['name'] as String,
      status = j['status'] as String?,
      lastError = j['lastError'] as String?,
      lastSyncAt = j['lastSyncAt'] == null ? null : DateTime.parse(j['lastSyncAt'] as String).toLocal(),
      accounts = [for (final a in j['accounts'] as List) OfAccount.fromJson(a as Map<String, dynamic>)];

  final String id;
  final String itemId;
  final String name;
  final String? status;
  final String? lastError;
  final DateTime? lastSyncAt;
  final List<OfAccount> accounts;
}

/// Open Finance (Pluggy): conexões dos bancos e a ligação de cada conta/cartão do banco a uma
/// conta/cartão do app. As transações novas das contas ligadas viram sugestões: a IA vincula ao
/// lançamento futuro (ou categoriza) e você aprova.
class OpenFinanceScreen extends StatefulWidget {
  const OpenFinanceScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const OpenFinanceScreen()));

  @override
  State<OpenFinanceScreen> createState() => _OpenFinanceScreenState();
}

class _OpenFinanceScreenState extends State<OpenFinanceScreen> {
  bool? _configured;
  List<OfItem> _items = [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _apply(dynamic j) {
    _configured = j['configured'] as bool? ?? false;
    _items = [for (final i in j['items'] as List) OfItem.fromJson(i as Map<String, dynamic>)];
    _error = null;
  }

  Future<void> _load() async {
    try {
      final j = await context.read<Session>().api.get('/open-finance');
      if (mounted) setState(() => _apply(j));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// Chama a API (que devolve a lista atualizada) com indicador de ocupado.
  Future<void> _run(Future<dynamic> Function() call, {String? done}) async {
    setState(() => _busy = true);
    try {
      final j = await call();
      if (!mounted) return;
      if (j is Map && j['items'] != null) {
        setState(() => _apply(j));
      } else {
        await _load();
      }
      if (done != null && mounted) showSnack(context, done);
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final controller = TextEditingController();
    final itemId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Conectar banco'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Conecte o banco na Pluggy (Meu Pluggy ou painel da Pluggy) e cole aqui o id do item (item id).',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Item id', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Conectar')),
        ],
      ),
    );
    if (itemId == null || itemId.isEmpty || !mounted) return;
    final api = context.read<Session>().api;
    await _run(
      () => api.post('/open-finance/items', {'itemId': itemId}),
      done: 'Banco conectado: agora ligue cada conta/cartão a uma do app',
    );
  }

  Future<void> _sync() async {
    final api = context.read<Session>().api;
    setState(() => _busy = true);
    try {
      final r = await api.post('/open-finance/sync') as Map;
      await _load();
      if (!mounted) return;
      final created = r['created'] as int? ?? 0;
      final errors = (r['errors'] as List?)?.length ?? 0;
      showSnack(
        context,
        [
          created == 0 ? 'Nenhuma transação nova' : created == 1 ? '1 transação nova' : '$created transações novas',
          if (errors > 0) '$errors erro(s): veja na conexão',
        ].join(' · '),
      );
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(OfItem item) async {
    final ok = await confirm(
      context,
      title: 'Remover conexão?',
      message: '"${item.name}" deixa de ser lido. As sugestões e lançamentos que já vieram dele continuam.',
      confirmLabel: 'Remover',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final api = context.read<Session>().api;
    await _run(() => api.delete('/open-finance/items/${item.id}'), done: 'Conexão removida');
  }

  Future<void> _link(OfAccount a) async {
    final catalog = context.read<Catalog>();
    // Valor: "acc:<id>", "card:<id>" ou "" (não sincronizar).
    final options = <String, String>{
      '': 'Não sincronizar',
      if (a.isCard)
        for (final c in catalog.activeCards) 'card:${c.id}': c.name
      else
        for (final acc in catalog.activeAccounts) 'acc:${acc.id}': acc.name,
    };
    final current = a.cardId != null ? 'card:${a.cardId}' : a.accountId != null ? 'acc:${a.accountId}' : '';
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(a.isCard ? 'Cartão do app para "${a.name}"' : 'Conta do app para "${a.name}"'),
        children: [
          for (final e in options.entries)
            ListTile(
              leading: Icon(e.key == current ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(e.value),
              onTap: () => Navigator.pop(ctx, e.key),
            ),
        ],
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    final body = picked.startsWith('card:')
        ? {'cardId': picked.substring(5), 'accountId': null}
        : picked.startsWith('acc:')
        ? {'accountId': picked.substring(4), 'cardId': null}
        : {'accountId': null, 'cardId': null};
    final api = context.read<Session>().api;
    await _run(() => api.patch('/open-finance/accounts/${a.id}', body));
  }

  Future<void> _pickSyncFrom(OfAccount a) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: a.syncFrom,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
      helpText: 'Transações a partir de',
    );
    if (picked == null || !mounted) return;
    final api = context.read<Session>().api;
    await _run(
      () => api.patch('/open-finance/accounts/${a.id}', {'syncFrom': apiDate(picked)}),
      done: 'Na próxima sincronização, lê a partir de ${shortDate(picked)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Open Finance'),
        actions: [
          if (_configured == true && _items.isNotEmpty)
            IconButton(tooltip: 'Buscar transações agora', onPressed: _busy ? null : _sync, icon: const Icon(Icons.sync)),
        ],
      ),
      floatingActionButton: _configured == true
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : _add,
              icon: const Icon(Icons.add_link),
              label: const Text('Conectar banco'),
            )
          : null,
      body: _error != null && _configured == null
          ? ErrorView(message: _error!, onRetry: _load)
          : _configured == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'As transações novas das contas ligadas viram sugestões. A IA procura a conta a pagar ou '
                      'receber (ou previsão, fatura, compra no cartão) que ela é; se não achar, sugere a categoria. '
                      'Nada entra sem a sua aprovação.',
                    ),
                  ),
                  if (_configured == false)
                    const EmptyView(
                      icon: Icons.account_balance_outlined,
                      message:
                          'Open Finance não configurado no servidor. Coloque PLUGGY_CLIENT_ID e PLUGGY_CLIENT_SECRET '
                          'no .env.prod e reinicie a API.',
                    )
                  else if (_items.isEmpty)
                    const EmptyView(icon: Icons.account_balance_outlined, message: 'Nenhum banco conectado.')
                  else
                    for (final item in _items) _itemCard(item),
                ],
              ),
            ),
    );
  }

  Widget _itemCard(OfItem item) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catalog = context.watch<Catalog>();
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final ok = item.status == null || item.status == 'UPDATED' || item.status == 'UPDATING';
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const IconBadge(icon: Icons.account_balance_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name, style: theme.textTheme.titleMedium),
                      Text(
                        [
                          if (item.status != null) item.status!,
                          item.lastSyncAt == null
                              ? 'ainda não sincronizado'
                              : 'lido em ${shortDate(item.lastSyncAt!)} '
                                    '${item.lastSyncAt!.hour.toString().padLeft(2, '0')}:'
                                    '${item.lastSyncAt!.minute.toString().padLeft(2, '0')}',
                        ].join(' · '),
                        style: muted?.copyWith(color: ok ? null : scheme.error),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    final api = context.read<Session>().api;
                    if (v == 'refresh') {
                      _run(() => api.post('/open-finance/items/${item.id}/refresh'), done: 'Contas atualizadas');
                    } else if (v == 'remove') {
                      _remove(item);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'refresh', child: Text('Ler contas de novo')),
                    PopupMenuItem(value: 'remove', child: Text('Remover conexão')),
                  ],
                ),
              ],
            ),
            if (item.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(item.lastError!, style: muted?.copyWith(color: scheme.error)),
              ),
            if (!ok)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  'A conexão precisa de atenção na Pluggy (consentimento vencido ou erro de login).',
                  style: muted?.copyWith(color: scheme.error),
                ),
              ),
            const SizedBox(height: 4),
            for (final a in item.accounts)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 4, right: 4),
                leading: Icon(a.isCard ? Icons.credit_card : Icons.account_balance_wallet_outlined),
                title: Text('${a.name}${a.number == null ? '' : ' · ${a.number}'}'),
                subtitle: Text(
                  a.linked
                      ? '→ ${a.isCard ? catalog.card(a.cardId)?.name ?? 'cartão' : catalog.account(a.accountId)?.name ?? 'conta'}'
                            ' · desde ${shortDate(a.syncFrom)}'
                      : 'Não sincroniza: toque para ligar a ${a.isCard ? 'um cartão' : 'uma conta'} do app',
                  style: a.linked ? null : TextStyle(color: scheme.tertiary),
                ),
                trailing: a.linked
                    ? IconButton(
                        tooltip: 'Ler a partir de',
                        icon: const Icon(Icons.event_outlined),
                        onPressed: _busy ? null : () => _pickSyncFrom(a),
                      )
                    : null,
                onTap: _busy ? null : () => _link(a),
              ),
          ],
        ),
      ),
    );
  }
}
