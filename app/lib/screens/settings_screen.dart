import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_updater.dart';
import '../state/device_features.dart';
import '../state/settings.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/stitch.dart';
import 'budgets_screen.dart';
import 'categories_screen.dart';
import 'merchant_aliases_screen.dart';
import 'notification_settings_screen.dart';
import 'open_finance_screen.dart';
import 'reminder_settings_screen.dart';
import 'saved_filters_screen.dart';
import 'tags_screen.dart';

/// Configurações do app. Novas parametrizações entram aqui, cada grupo na sua seção.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final theme = Theme.of(context);

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          section('Lançamentos'),
          ListTile(
            title: const Text('Compras no cartão'),
            subtitle: const Text('Como as compras aparecem na lista de lançamentos'),
          ),
          RadioGroup<CardDateView>(
            groupValue: settings.cardDateView,
            onChanged: (v) {
              if (v != null) settings.setCardDateView(v);
            },
            child: const Column(
              children: [
                RadioListTile<CardDateView>(
                  value: CardDateView.invoice,
                  title: Text('Data do pagamento, agrupadas na fatura'),
                  subtitle: Text(
                    'Um lançamento por cartão no vencimento da fatura, no mês em que você paga. '
                    'Toque nele para ver as compras (fluxo de caixa)',
                  ),
                ),
                RadioListTile<CardDateView>(
                  value: CardDateView.purchase,
                  title: Text('Data da compra'),
                  subtitle: Text('Mostra cada compra no dia em que foi feita'),
                ),
              ],
            ),
          ),
          SwitchListTile(
            value: settings.includeForecasts,
            onChanged: settings.setIncludeForecasts,
            title: const Text('Considerar previsões por padrão'),
            subtitle: const Text(
              'Valor inicial do "Considerar previsões" na lista de lançamentos e nos relatórios. '
              'Previsões abertas entram pelo valor que ainda falta abater',
            ),
          ),
          const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Stitch(indent: 16, endIndent: 16)),
          section('Cadastros'),
          ListTile(
            leading: const Icon(Icons.label_outline),
            title: const Text('Categorias'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => CategoriesScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.sell_outlined),
            title: const Text('Tags'),
            subtitle: const Text('Marcadores que juntam lançamentos de categorias diferentes'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => TagsScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.savings_outlined),
            title: const Text('Orçamentos'),
            subtitle: const Text('Quanto gastar por mês em cada categoria'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => BudgetsScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.bookmarks_outlined),
            title: const Text('Filtros salvos'),
            subtitle: const Text('Filtro preferido de cada relatório e do Início'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => SavedFiltersScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Notificações dos bancos'),
            subtitle: const Text('Ler notificações e sugerir lançamentos (ou baixas) para aprovar'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => NotificationSettingsScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.account_balance_outlined),
            title: const Text('Open Finance'),
            subtitle: const Text('Bancos conectados pela Pluggy: transações novas viram sugestões'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => OpenFinanceScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Nomes de estabelecimentos'),
            subtitle: const Text('Nome estranho do banco ou do OFX → o nome que você escolheu'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => MerchantAliasesScreen.open(context),
          ),
          if (DeviceFeatures.supported)
            ListTile(
              leading: const Icon(Icons.alarm_outlined),
              title: const Text('Lembretes de vencimento'),
              subtitle: const Text('Notificação no celular do que vence (e do que atrasou)'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => ReminderSettingsScreen.open(context),
            ),
          if (AppUpdater.supported) ...[
            const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Stitch(indent: 16, endIndent: 16)),
            section('Aplicativo'),
            FutureBuilder<AppVersion?>(
              future: AppUpdater.installed(),
              builder: (context, snap) => ListTile(
                leading: const Icon(Icons.system_update_alt),
                title: const Text('Buscar atualização'),
                subtitle: Text(snap.data == null ? 'Confere no servidor se há versão nova' : 'Versão instalada: ${snap.data}'),
                onTap: () => checkForAppUpdate(context),
              ),
            ),
          ],
          const SizedBox(height: 40),
          const Center(child: SewMark(size: 22)),
          const SizedBox(height: 6),
          Center(
            child: Text(
              'feito sob medida',
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
