import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/catalog.dart';
import '../state/offline.dart';
import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import 'common.dart';

/// Envia a fila agora; se algo foi, recarrega os dados.
Future<void> syncNow(BuildContext context, {bool retryFailed = false, bool quiet = false}) async {
  final session = context.read<Session>();
  final catalog = context.read<Catalog>();
  final messenger = quiet ? null : ScaffoldMessenger.maybeOf(context);
  final offline = session.offline;
  final before = offline.queue.length;
  final wasOffline = !offline.online;
  // Sem conexão: testa de verdade o servidor (se responder, o app volta a ficar online sozinho).
  if (wasOffline) {
    try {
      await session.api.get('/health');
    } catch (_) {}
  }
  final sent = await offline.sync(session.api, retryFailed: retryFailed);
  if (sent > 0) await catalog.refresh();
  if (quiet || messenger == null) return;
  final left = offline.queue.length;
  final msg = sent > 0
      ? (left == 0 ? 'Tudo enviado ($sent)' : '$sent enviado(s); $left ainda na fila')
      : before == 0
      ? (offline.online
            ? (wasOffline ? 'Conectado de novo ao servidor' : 'Conectado ao servidor · nada para enviar')
            : 'Sem conexão com o servidor. Confira o Tailscale e a internet do celular')
      : offline.online
      ? 'O servidor recusou: confira os itens marcados'
      : 'Ainda sem conexão: tenta de novo sozinho';
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

String _hour(DateTime d) {
  final now = DateTime.now();
  final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  return sameDay(d, now) ? hm : '${shortDate(d)} $hm';
}

/// Faixa acima das abas: sem conexão (e de quando são os dados) e o que espera envio.
class OfflineBar extends StatelessWidget {
  const OfflineBar({super.key});

  @override
  Widget build(BuildContext context) {
    final offline = context.watch<OfflineStore>();
    final pending = offline.queue.length;
    if (offline.online && pending == 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final failed = offline.queue.any((o) => o.error != null);
    final parts = [
      if (!offline.online)
        offline.staleSince == null ? 'Sem conexão' : 'Sem conexão · dados de ${_hour(offline.staleSince!)}',
      if (pending > 0) pending == 1 ? '1 aguardando envio' : '$pending aguardando envio',
    ];
    final color = failed ? scheme.errorContainer : scheme.tertiaryContainer;
    final onColor = failed ? scheme.onErrorContainer : scheme.onTertiaryContainer;
    return Material(
      key: const ValueKey('offlineBar'),
      color: color,
      child: InkWell(
        onTap: pending > 0 ? () => showPendingSheet(context) : () => syncNow(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Icon(offline.online ? Icons.cloud_upload_outlined : Icons.cloud_off_outlined, size: 18, color: onColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  parts.join(' · '),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: onColor),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (offline.syncing)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: onColor, visualDensity: VisualDensity.compact),
                  onPressed: () => pending > 0 ? showPendingSheet(context) : syncNow(context),
                  child: Text(pending > 0 ? 'Ver' : 'Tentar'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lista do que está na fila, com enviar agora e descartar.
Future<void> showPendingSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (ctx) => ChangeNotifierProvider.value(
    value: context.read<OfflineStore>(),
    child: Consumer<OfflineStore>(
      builder: (ctx, offline, _) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: const Text('Aguardando envio'),
                subtitle: Text(
                  offline.online
                      ? 'Feito sem conexão. Vai para o servidor sozinho; os saldos se atualizam depois.'
                      : 'Sem conexão agora. Vai para o servidor sozinho quando ele voltar a responder.',
                ),
              ),
              if (offline.queue.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nada na fila.')),
              for (final op in offline.queue) PendingTile(op: op),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: FilledButton.icon(
                  onPressed: offline.queue.isEmpty || offline.syncing
                      ? null
                      : () => syncNow(context, retryFailed: true),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Enviar agora'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  ),
);

/// Um item da fila: como o lançamento vai ficar, com descartar.
class PendingTile extends StatelessWidget {
  const PendingTile({super.key, required this.op});
  final PendingOp op;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final date = op.date == null ? null : DateTime.tryParse(op.date!);
    final subtitle = [
      if (op.isDismiss) 'Sugestão recusada',
      if (date != null) '${shortDate(date)}/${date.year}',
      if (op.where != null) op.where!,
    ].join(' · ');
    return ListTile(
      key: ValueKey('pending-${op.id}'),
      leading: Icon(
        op.error != null ? Icons.error_outline : Icons.schedule,
        color: op.error != null ? theme.colorScheme.error : theme.colorScheme.tertiary,
      ),
      title: Text(op.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        op.error != null
            ? 'Recusado: ${op.error}'
            : (subtitle.isEmpty ? 'Aguardando envio' : '$subtitle · aguardando envio'),
        style: op.error != null ? TextStyle(color: theme.colorScheme.error) : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (op.amount != null)
            Text(
              '${op.income ? '+' : '-'}${money(op.amount!)}',
              style: SewFonts.mono(
                theme.textTheme.bodyMedium,
              ).copyWith(color: op.income ? colors.income : colors.expense, fontWeight: FontWeight.w600),
            ),
          IconButton(
            tooltip: 'Descartar',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final offline = context.read<OfflineStore>();
              final ok = await confirm(
                context,
                title: 'Descartar?',
                message: '"${op.label}" ainda não foi para o servidor e será apagado do celular.',
                confirmLabel: 'Descartar',
                destructive: true,
              );
              if (ok) offline.discard(op);
            },
          ),
        ],
      ),
    );
  }
}

/// Na lista de lançamentos: o que foi lançado sem conexão e ainda não subiu.
class PendingSection extends StatelessWidget {
  const PendingSection({super.key});

  @override
  Widget build(BuildContext context) {
    final items = context.watch<OfflineStore>().pendingEntries;
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('pendingSection'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                Icon(Icons.cloud_upload_outlined, size: 18, color: theme.colorScheme.tertiary),
                const SizedBox(width: 8),
                Expanded(child: Text('Aguardando envio', style: theme.textTheme.titleSmall)),
              ],
            ),
          ),
          for (final op in items) PendingTile(op: op),
        ],
      ),
    );
  }
}
