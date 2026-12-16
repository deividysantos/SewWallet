import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/device_features.dart';
import '../state/notification_reader.dart';
import '../state/offline.dart';
import '../state/session.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/offline_bar.dart';
import '../widgets/stitch.dart';
import 'accounts_screen.dart';
import 'cards_screen.dart';
import 'dashboard_screen.dart';
import 'reports_screen.dart';
import 'transaction_form.dart';
import 'transactions_screen.dart';

/// Navegação principal (abas na parte de baixo).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  StreamSubscription<String>? _actions;
  Timer? _offlineTimer;
  late final OfflineStore _offline;

  @override
  void initState() {
    super.initState();
    // Cada recarga dos dados atualiza o widget da tela inicial.
    Catalog.onRefreshed = DeviceFeatures.refreshWidget;
    context.read<Catalog>().refresh();
    // Notificações de banco que ficaram na fila do celular (sem conexão) vão agora.
    NotificationReader.flush();
    // Modo offline: envia o que ficou na fila, e de novo quando o servidor voltar a responder.
    WidgetsBinding.instance.addObserver(this);
    final offline = _offline = context.read<Session>().offline;
    offline.onBackOnline = () {
      if (!mounted) return;
      syncNow(context, quiet: true);
      if (offline.queue.isEmpty) context.read<Catalog>().refresh();
    };
    syncNow(context, quiet: true);
    _offlineTimer = Timer.periodic(const Duration(seconds: 30), (_) => _checkOffline());
    // Reagenda os lembretes (o Android esquece depois de uma atualização do app).
    DeviceFeatures.ensureScheduled();
    // Atalhos do widget / toque na notificação.
    _actions = DeviceFeatures.actions.listen(_handleAction);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final a = await DeviceFeatures.takeLaunchAction();
      if (a != null) _handleAction(a);
      // Versão nova no servidor: avisa com um botão "Atualizar" (só no Android).
      if (mounted) checkForAppUpdate(context, quiet: true);
    });
  }

  @override
  void dispose() {
    _actions?.cancel();
    _offlineTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _offline.onBackOnline = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkOffline();
  }

  /// Sem conexão: pergunta ao servidor se voltou (se sim, [OfflineStore.onBackOnline] envia e recarrega).
  /// Com conexão e fila: envia.
  Future<void> _checkOffline() async {
    final session = context.read<Session>();
    final offline = session.offline;
    if (!offline.online) {
      try {
        await session.api.get('/health');
      } catch (_) {}
    } else if (offline.queue.any((o) => o.error == null)) {
      await syncNow(context, quiet: true);
    }
  }

  Future<void> _handleAction(String action) async {
    if (!mounted) return;
    // Aberto pelo widget com o app frio: o formulário precisa das contas carregadas.
    final catalog = context.read<Catalog>();
    if (!catalog.loaded && action != 'transactions') await catalog.refresh();
    if (!mounted) return;
    switch (action) {
      case 'expense':
        TransactionForm.open(context, type: TxType.expense);
      case 'income':
        TransactionForm.open(context, type: TxType.income);
      case 'card':
        TransactionForm.open(context, type: TxType.expense, card: true);
      case 'transactions':
        Navigator.of(context).popUntil((r) => r.isFirst);
        setState(() => _index = 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [DashboardScreen(), TransactionsScreen(), AccountsScreen(), CardsScreen(), ReportsScreen()],
      ),
      bottomNavigationBar: ColoredBox(
        color: Theme.of(context).navigationBarTheme.backgroundColor ?? Theme.of(context).colorScheme.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const OfflineBar(),
            // Pesponto separando o conteúdo da barra.
            Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
            const SizedBox(height: 3),
            const Stitch(indent: 12, endIndent: 12),
            NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: 'Início',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Lançamentos',
                ),
                NavigationDestination(
                  icon: Icon(Icons.account_balance_outlined),
                  selectedIcon: Icon(Icons.account_balance),
                  label: 'Contas',
                ),
                NavigationDestination(
                  icon: Icon(Icons.credit_card_outlined),
                  selectedIcon: Icon(Icons.credit_card),
                  label: 'Cartões',
                ),
                NavigationDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights),
                  label: 'Relatórios',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
