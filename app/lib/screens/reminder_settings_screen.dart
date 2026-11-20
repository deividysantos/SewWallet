import 'package:flutter/material.dart';

import '../state/device_features.dart';
import '../widgets/common.dart';

/// Lembretes de vencimento (só Android): uma notificação por dia, no horário escolhido, com o
/// que vence nos próximos dias e o que já atrasou. Funciona com o app fechado.
class ReminderSettingsScreen extends StatefulWidget {
  const ReminderSettingsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReminderSettingsScreen()));

  @override
  State<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends State<ReminderSettingsScreen> with WidgetsBindingObserver {
  ReminderConfig? _config;
  bool _allowed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Voltou das configurações do Android: confere a permissão de novo.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final c = await DeviceFeatures.reminderConfig();
    final allowed = await DeviceFeatures.notificationsAllowed();
    if (mounted) {
      setState(() {
        _config = c;
        _allowed = allowed;
      });
    }
  }

  Future<void> _save(ReminderConfig c) async {
    setState(() => _config = c);
    await DeviceFeatures.setReminderConfig(c);
  }

  Future<void> _toggle(bool v) async {
    if (v && !_allowed) {
      final ok = await DeviceFeatures.requestNotificationPermission();
      if (!mounted) return;
      setState(() => _allowed = ok);
      if (!ok) {
        showSnack(context, 'Libere as notificações do SewWallet para receber os lembretes');
        return;
      }
    }
    await _save(_config!.copyWith(enabled: v));
  }

  Future<void> _pickTime() async {
    final c = _config!;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: c.hour, minute: c.minute));
    if (t != null) await _save(c.copyWith(hour: t.hour, minute: t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Lembretes de vencimento')),
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                SwitchListTile(
                  value: c.enabled,
                  onChanged: _toggle,
                  secondary: const Icon(Icons.alarm_outlined),
                  title: const Text('Avisar o que vai vencer'),
                  subtitle: const Text(
                    'Uma notificação por dia com as despesas pendentes e faturas a pagar. '
                    'Várias de uma vez viram uma lista com o total.',
                  ),
                ),
                if (!_allowed)
                  Card(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.notifications_off_outlined),
                      title: const Text('Notificações bloqueadas'),
                      subtitle: const Text('Libere nas configurações do Android para os lembretes aparecerem.'),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: DeviceFeatures.openNotificationSettings,
                    ),
                  ),
                ListTile(
                  enabled: c.enabled,
                  leading: const Icon(Icons.schedule),
                  title: const Text('Horário'),
                  subtitle: Text(
                    '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')} '
                    '(o Android pode atrasar alguns minutos para poupar bateria)',
                  ),
                  onTap: c.enabled ? _pickTime : null,
                ),
                ListTile(
                  enabled: c.enabled,
                  leading: const Icon(Icons.date_range_outlined),
                  title: const Text('Antecedência'),
                  subtitle: Text(switch (c.days) {
                    0 => 'Só o que vence no dia',
                    1 => 'Hoje e amanhã',
                    _ => 'Hoje e os próximos ${c.days} dias',
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final d in const [0, 1, 2, 3, 5, 7])
                        ChoiceChip(
                          label: Text(d == 0 ? 'No dia' : '$d ${d == 1 ? 'dia' : 'dias'}'),
                          selected: c.days == d,
                          onSelected: c.enabled ? (_) => _save(c.copyWith(days: d)) : null,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      if (!_allowed && !await DeviceFeatures.requestNotificationPermission()) return;
                      await DeviceFeatures.testReminder();
                      if (context.mounted) showSnack(context, 'Buscando o que vence… a notificação chega em instantes');
                    },
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('Mostrar agora'),
                  ),
                ),
                const SizedBox(height: 24),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.widgets_outlined),
                  title: const Text('Widget na tela inicial'),
                  subtitle: const Text(
                    'Saldo das contas, o que vence nos próximos dias e atalhos para lançar despesa e receita. '
                    'Toque e segure na tela inicial → Widgets → SewWallet, ou use o botão.',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      final ok = await DeviceFeatures.pinWidget();
                      if (!ok && context.mounted) {
                        showSnack(context, 'Este launcher não deixa adicionar por aqui; adicione pela tela inicial');
                      }
                    },
                    icon: const Icon(Icons.add_to_home_screen),
                    label: const Text('Adicionar widget'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: Text(
                    'Os lembretes e o widget buscam os dados direto no servidor: o celular precisa estar com o '
                    'Tailscale ligado. Sem conexão, o widget mostra o último valor que conseguiu.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
    );
  }
}
