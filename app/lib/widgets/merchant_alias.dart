import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/session.dart';
import 'common.dart';

const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', //
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n',
};
final _installment = RegExp(r'\s*-?\s*parcela\s+\d{1,3}\s*/\s*\d{1,3}\s*$', caseSensitive: false);

/// Mesma chave da API: sem "parcela x/y", sem acento, maiúsculas, só letras e números.
String merchantKey(String raw) {
  final s = raw.replaceFirst(_installment, '').toLowerCase().split('').map((c) => _accents[c] ?? c).join();
  return s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), ' ').trim();
}

/// Vale perguntar? O nome escolhido é outro (não só caixa/acento/pontuação) e o nome cru não é vazio.
bool aliasWorthAsking(String? raw, String name) {
  if (raw == null || name.trim().isEmpty) return false;
  final key = merchantKey(raw);
  return key.isNotEmpty && key != merchantKey(name);
}

/// Depois de trocar o nome de um lançamento vindo do banco: pergunta se deve usar o novo nome
/// sempre que chegar esse estabelecimento. Retorna true se criou o vínculo.
Future<bool> offerMerchantAlias(BuildContext context, {required String rawName, required String name}) async {
  if (!aliasWorthAsking(rawName, name)) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.link),
      title: const Text('Lembrar este nome?'),
      content: Text('Quando chegar "$rawName" numa notificação do banco ou num OFX, usar "${name.trim()}".'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Agora não')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lembrar')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  return _save(context, [(rawName, name.trim())]);
}

/// Vários nomes trocados de uma vez (importação de OFX): uma pergunta com a lista para marcar.
Future<int> offerMerchantAliases(BuildContext context, List<(String raw, String name)> renames) async {
  final seen = <String>{};
  final items = [
    for (final r in renames)
      if (aliasWorthAsking(r.$1, r.$2) && seen.add(merchantKey(r.$1))) (r.$1, r.$2.trim()),
  ];
  if (items.isEmpty) return 0;
  final picked = {for (var i = 0; i < items.length; i++) i};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        icon: const Icon(Icons.link),
        title: Text(items.length == 1 ? 'Lembrar este nome?' : 'Lembrar estes nomes?'),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Nas próximas notificações e arquivos, o nome do banco vira o que você escolheu.'),
              ),
              for (var i = 0; i < items.length; i++)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: picked.contains(i),
                  onChanged: (v) => set(() => v == true ? picked.add(i) : picked.remove(i)),
                  title: Text(items[i].$2),
                  subtitle: Text(items[i].$1, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Agora não')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lembrar')),
        ],
      ),
    ),
  );
  if (ok != true || picked.isEmpty || !context.mounted) return 0;
  final chosen = [for (final i in picked.toList()..sort()) items[i]];
  return await _save(context, chosen) ? chosen.length : 0;
}

Future<bool> _save(BuildContext context, List<(String, String)> items) async {
  final api = context.read<Session>().api;
  try {
    var renamed = 0;
    for (final (raw, name) in items) {
      final r = await api.post('/merchant-aliases', {'rawName': raw, 'name': name});
      renamed += (r is Map ? r['renamedSuggestions'] as int? : null) ?? 0;
    }
    if (context.mounted) {
      showSnack(
        context,
        '${items.length == 1 ? 'Nome lembrado' : '${items.length} nomes lembrados'}'
        '${renamed > 0 ? ' · $renamed sugestão(ões) renomeada(s)' : ''}',
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, e.toString());
    return false;
  }
}
