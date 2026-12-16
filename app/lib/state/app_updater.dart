import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api/api_client.dart';

/// Versão do app (a instalada ou a publicada no servidor).
class AppVersion {
  const AppVersion({required this.name, required this.build});

  /// Ex.: 0.12.5
  final String name;

  /// versionCode do Android (o número depois do "+" no pubspec).
  final int build;

  @override
  String toString() => '$name ($build)';
}

/// Versão mais nova publicada no servidor.
class AvailableUpdate {
  const AvailableUpdate({required this.version, required this.size});

  final AppVersion version;

  /// Tamanho do APK em bytes.
  final int size;
}

/// Resultado de [AppUpdater.install].
enum InstallResult { started, needsPermission }

/// Atualização do app sem loja: pergunta ao servidor qual é a versão mais nova, baixa o APK e
/// abre o instalador do Android (que sempre pede a confirmação do usuário).
/// O lado nativo está na MainActivity ("sewwallet/update").
class AppUpdater {
  AppUpdater._();

  static const _channel = MethodChannel('sewwallet/update');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Versão instalada no celular (null fora do Android).
  static Future<AppVersion?> installed() async {
    if (!supported) return null;
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('version');
      if (m == null) return null;
      return AppVersion(name: m['name'] as String? ?? '?', build: (m['code'] as num).toInt());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// A versão publicada no servidor, se for mais nova que a instalada. Sem rede, sem versão
  /// publicada ou qualquer erro: null (atualização nunca atrapalha o uso do app).
  static Future<AvailableUpdate?> check(ApiClient api) async {
    final current = await installed();
    if (current == null) return null;
    try {
      final data = await api.get('/app/latest');
      if (data is! Map) return null;
      final build = (data['build'] as num).toInt();
      if (build <= current.build) return null;
      return AvailableUpdate(
        version: AppVersion(name: data['version'] as String, build: build),
        size: (data['size'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Baixa o APK para a pasta de cache do app, informando o progresso (0 a 1).
  /// O mesmo endereço do servidor que o app já usa; [client] só é passado nos testes.
  static Future<String> download(
    String baseUrl,
    AvailableUpdate update, {
    void Function(double progress)? onProgress,
    http.Client? client,
  }) async {
    final dir = await _channel.invokeMethod<String>('downloadDir');
    if (dir == null) throw ApiException('Não foi possível preparar o download');
    final path = '$dir/sewwallet-${update.version.name}-${update.version.build}.apk';
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;

    final c = client ?? http.Client();
    final sink = File(path).openWrite();
    try {
      final response = await c
          .send(_get('$base/app/download'))
          .timeout(const Duration(seconds: 20), onTimeout: () => throw ApiException('O servidor demorou para responder'));
      if (response.statusCode != 200) throw ApiException('Erro ${response.statusCode} ao baixar a atualização');
      var received = 0;
      await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(update.size > 0 ? (received / update.size).clamp(0, 1).toDouble() : 0);
      }
      await sink.flush();
      await sink.close();
      if (received != update.size) {
        throw ApiException('Download incompleto ($received de ${update.size} bytes). Tente de novo');
      }
      return path;
    } on ApiException {
      await _discard(sink, path);
      rethrow;
    } catch (e) {
      await _discard(sink, path);
      throw ApiException(e is TimeoutException ? 'A conexão caiu durante o download' : 'Sem conexão com o servidor');
    } finally {
      if (client == null) c.close();
    }
  }

  static http.Request _get(String url) => http.Request('GET', Uri.parse(url));

  static Future<void> _discard(IOSink sink, String path) async {
    try {
      await sink.close();
      await File(path).delete();
    } catch (_) {}
  }

  /// Abre o instalador do Android. Na primeira vez o Android pede para liberar "instalar apps
  /// desconhecidos" para o SewWallet: abrimos essa tela e o usuário volta e repete.
  static Future<InstallResult> install(String path) async {
    final r = await _channel.invokeMethod<String>('install', {'path': path});
    return r == 'needsPermission' ? InstallResult.needsPermission : InstallResult.started;
  }
}
