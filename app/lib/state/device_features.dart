import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Configuração dos lembretes de vencimento (lida também pelo lado nativo, em
/// FlutterSharedPreferences, chaves "flutter.reminders.*").
class ReminderConfig {
  const ReminderConfig({required this.enabled, required this.hour, required this.minute, required this.days});

  final bool enabled;

  /// Horário do aviso diário.
  final int hour;
  final int minute;

  /// Quantos dias à frente avisar (0 = só o que vence hoje). Atrasados sempre entram.
  final int days;

  ReminderConfig copyWith({bool? enabled, int? hour, int? minute, int? days}) => ReminderConfig(
    enabled: enabled ?? this.enabled,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    days: days ?? this.days,
  );
}

/// Recursos do Android fora do app: lembretes de vencimento (notificação diária), widget da
/// tela inicial e atalhos que abrem o app num formulário. O trabalho pesado fica no lado nativo
/// (ReminderWorker.kt, BalanceWidget.kt), que fala direto com a API usando o token salvo.
class DeviceFeatures {
  DeviceFeatures._();

  static const _channel = MethodChannel('sewwallet/device');
  static const _kEnabled = 'reminders.enabled';
  static const _kHour = 'reminders.hour';
  static const _kMinute = 'reminders.minute';
  static const _kDays = 'reminders.days';

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static final _actions = StreamController<String>.broadcast();

  /// Ações vindas de fora com o app já aberto (widget, toque na notificação).
  static Stream<String> get actions => _actions.stream;

  static bool _listening = false;

  static void _listen() {
    if (_listening || !supported) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'launchAction' && call.arguments is String) _actions.add(call.arguments as String);
    });
  }

  static Future<T> _call<T>(String method, T fallback, [Object? args]) async {
    if (!supported) return fallback;
    _listen();
    try {
      return await _channel.invokeMethod<T>(method, args) ?? fallback;
    } on MissingPluginException {
      return fallback;
    } on PlatformException {
      return fallback;
    }
  }

  /// Ação que abriu o app (expense, income, transactions), uma vez só.
  static Future<String?> takeLaunchAction() => _call<String?>('takeLaunchAction', null);

  static Future<ReminderConfig> reminderConfig() async {
    final p = await SharedPreferences.getInstance();
    return ReminderConfig(
      enabled: p.getBool(_kEnabled) ?? false,
      hour: p.getInt(_kHour) ?? 9,
      minute: p.getInt(_kMinute) ?? 0,
      days: p.getInt(_kDays) ?? 3,
    );
  }

  /// Salva e reagenda o aviso diário.
  static Future<void> setReminderConfig(ReminderConfig c) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kEnabled, c.enabled);
    await p.setInt(_kHour, c.hour);
    await p.setInt(_kMinute, c.minute);
    await p.setInt(_kDays, c.days);
    await _call<void>('scheduleReminders', null);
  }

  /// Garante o agendamento (ao abrir o app, por exemplo depois de uma atualização).
  static Future<void> ensureScheduled() => _call<void>('scheduleReminders', null);

  static Future<bool> notificationsAllowed() => _call('notificationsAllowed', false);

  /// Pede a permissão de notificações (Android 13+). Retorna se ficou liberada.
  static Future<bool> requestNotificationPermission() => _call('requestNotificationPermission', false);

  static Future<void> openNotificationSettings() => _call<void>('openNotificationSettings', null);

  /// Busca agora e mostra a notificação (mesmo sem nada vencendo, para conferir o visual).
  static Future<void> testReminder() => _call<void>('testReminder', null);

  /// Atualiza o widget da tela inicial (saldo e o que vence).
  static Future<void> refreshWidget() => _call<void>('refreshWidget', null);

  /// Pede ao Android para fixar o widget na tela inicial (nem todo launcher aceita).
  static Future<bool> pinWidget() => _call('pinWidget', false);
}
