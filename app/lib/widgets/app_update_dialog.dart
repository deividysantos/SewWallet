import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../state/app_updater.dart';
import '../state/session.dart';

/// Pergunta se quer atualizar e faz o download + abre o instalador do Android.
Future<void> showAppUpdateDialog(BuildContext context, AvailableUpdate update) => showDialog<void>(
  context: context,
  builder: (_) => _AppUpdateDialog(update: update, baseUrl: context.read<Session>().serverUrl),
);

/// Confere se há versão nova. [quiet]: sem aviso quando não há (checagem ao abrir o app).
Future<void> checkForAppUpdate(BuildContext context, {bool quiet = false}) async {
  if (!AppUpdater.supported) return;
  final session = context.read<Session>();
  final messenger = ScaffoldMessenger.of(context);
  final update = await AppUpdater.check(session.api);
  if (!context.mounted) return;
  if (update == null) {
    if (!quiet) messenger.showSnackBar(const SnackBar(content: Text('Você já está na versão mais recente')));
    return;
  }
  if (quiet) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('Nova versão ${update.version.name} disponível'),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(label: 'Atualizar', onPressed: () => showAppUpdateDialog(context, update)),
      ),
    );
  } else {
    await showAppUpdateDialog(context, update);
  }
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.update, required this.baseUrl});

  final AvailableUpdate update;
  final String baseUrl;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _busy = false;
  double _progress = 0;
  String? _error;
  String? _path;

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Já baixado (o usuário voltou da tela de permissão): só reabre o instalador.
      _path ??= await AppUpdater.download(
        widget.baseUrl,
        widget.update,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      final result = await AppUpdater.install(_path!);
      if (!mounted) return;
      if (result == InstallResult.started) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Libere "Permitir desta fonte" para o SewWallet na tela que abriu, volte aqui e toque em Instalar de novo.';
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Não foi possível abrir o instalador';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mb = (widget.update.size / (1024 * 1024)).toStringAsFixed(1);
    return AlertDialog(
      title: const Text('Atualizar o SewWallet'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Versão ${widget.update.version} · $mb MB'),
          const SizedBox(height: 4),
          Text(
            'O Android vai pedir para confirmar a instalação. Seus dados continuam como estão.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progress > 0 && _progress < 1 ? _progress : null),
            const SizedBox(height: 4),
            Text('Baixando… ${(_progress * 100).round()}%', style: theme.textTheme.labelSmall),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Agora não')),
        FilledButton(
          onPressed: _busy ? null : _start,
          child: Text(_error == null ? 'Instalar' : 'Tentar de novo'),
        ),
      ],
    );
  }
}
