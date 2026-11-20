import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/session.dart';
import '../util/format.dart';
import '../widgets/common.dart';

/// Tags: marcadores livres que atravessam categorias (ex.: "viagem", "reforma").
class TagsScreen extends StatelessWidget {
  const TagsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TagsScreen()));

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final tags = catalog.tags;
    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      body: tags.isEmpty
          ? const EmptyView(
              icon: Icons.sell_outlined,
              message: 'Nenhuma tag ainda.\nUse tags para juntar lançamentos de categorias diferentes, '
                  'como "viagem" ou "reforma".',
            )
          : RefreshIndicator(
              onRefresh: catalog.refresh,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  for (final t in tags)
                    ListTile(
                      leading: IconBadge(icon: Icons.sell_outlined, color: hexColor(t.color)),
                      title: Text(t.name),
                      subtitle: Text(t.count == 1 ? '1 lançamento' : '${t.count} lançamentos'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => editTag(context, existing: t),
                    ),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Nova tag',
        onPressed: () => editTag(context),
        child: const Icon(Icons.add),
      ),
    );
  }
}

/// Cria ou edita uma tag num diálogo. Retorna a tag salva (null se cancelou ou excluiu).
Future<TagRef?> editTag(BuildContext context, {TagRef? existing, String? initialName}) =>
    showDialog<TagRef>(context: context, builder: (_) => _TagDialog(existing: existing, initialName: initialName));

class _TagDialog extends StatefulWidget {
  const _TagDialog({this.existing, this.initialName});
  final TagRef? existing;
  final String? initialName;

  @override
  State<_TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<_TagDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? widget.initialName ?? '');
  late String? _color = widget.existing?.color ?? tagDefaultColor;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe o nome');
      return;
    }
    final api = context.read<Session>().api;
    final catalog = context.read<Catalog>();
    setState(() => _saving = true);
    try {
      final body = {'name': name, 'color': _color};
      final j = widget.existing == null
          ? await api.post('/tags', body)
          : await api.put('/tags/${widget.existing!.id}', body);
      await catalog.refresh();
      if (mounted) Navigator.pop(context, TagRef.fromJson(j as Map<String, dynamic>));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final t = widget.existing!;
    final ok = await confirm(
      context,
      title: 'Excluir tag',
      message: 'A tag "${t.name}" sai de ${t.count == 1 ? '1 lançamento' : '${t.count} lançamentos'}. '
          'Os lançamentos continuam.',
      confirmLabel: 'Excluir',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final api = context.read<Session>().api;
    final catalog = context.read<Catalog>();
    setState(() => _saving = true);
    try {
      await api.delete('/tags/${t.id}');
      await catalog.refresh();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nova tag' : 'Editar tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(labelText: 'Nome', errorText: _error),
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 8),
          ColorChoice(value: _color, onChanged: (c) => setState(() => _color = c)),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: _saving ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Excluir'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Salvar')),
      ],
    );
  }
}
