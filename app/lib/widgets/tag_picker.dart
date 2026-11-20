import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../screens/tags_screen.dart';
import '../state/catalog.dart';
import '../util/format.dart';

/// Etiqueta pequena de uma tag (lista de lançamentos).
class TagChip extends StatelessWidget {
  const TagChip(this.tag, {super.key});
  final TagRef tag;

  @override
  Widget build(BuildContext context) {
    final c = hexColor(tag.color) ?? Theme.of(context).colorScheme.tertiary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(
        '#${tag.name}',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: c, fontWeight: FontWeight.w600),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Escolha de tags no formulário: marca/desmarca e cria uma nova sem sair da tela.
class TagPicker extends StatelessWidget {
  const TagPicker({super.key, required this.selected, required this.onChanged});

  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Tags', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final t in catalog.tags)
              FilterChip(
                label: Text(t.name),
                selected: selected.contains(t.id),
                visualDensity: VisualDensity.compact,
                avatar: selected.contains(t.id)
                    ? null
                    : Icon(Icons.sell_outlined, size: 16, color: hexColor(t.color) ?? theme.colorScheme.tertiary),
                onSelected: (v) => onChanged(v ? ({...selected, t.id}) : ({...selected}..remove(t.id))),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('Nova tag'),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                final t = await editTag(context);
                if (t != null) onChanged({...selected, t.id});
              },
            ),
          ],
        ),
      ],
    );
  }
}
