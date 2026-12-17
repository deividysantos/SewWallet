import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../state/offline.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.status, this.isConnection = false});

  final String message;
  final int? status;

  /// Não chegou resposta do servidor (sem rede, servidor fora do ar ou demorou demais).
  final bool isConnection;

  @override
  String toString() => message;
}

/// Cliente HTTP da API do SewWallet. Valores em centavos, datas AAAA-MM-DD.
///
/// Com [offline]: cada leitura (GET) bem-sucedida fica guardada no celular e, sem conexão,
/// a última versão guardada é devolvida no lugar do erro.
class ApiClient {
  ApiClient({required this.baseUrl, this.token, this.onUnauthorized, this.offline, http.Client? client})
    : _client = client ?? _defaultClient;

  final String baseUrl;
  final String? token;
  final void Function()? onUnauthorized;
  final OfflineStore? offline;
  final http.Client _client;

  static final _defaultClient = http.Client();

  static const _timeout = Duration(seconds: 20);

  /// Leitura que já tem versão guardada: sem resposta rápida, mostra a guardada.
  static const _cachedTimeout = Duration(seconds: 8);

  Future<dynamic> get(String path, {Map<String, String?>? query}) => _send('GET', path, query: query);

  /// [timeout]: para chamadas que demoram de propósito (a IA escrevendo, leitura na Pluggy).
  Future<dynamic> post(String path, [Object? body, String? idempotencyKey, Duration? timeout]) =>
      _send('POST', path, body: body ?? {}, idempotencyKey: idempotencyKey, timeout: timeout);

  Future<dynamic> put(String path, Object body, {Map<String, String?>? query}) =>
      _send('PUT', path, body: body, query: query);

  Future<dynamic> patch(String path, Object body) => _send('PATCH', path, body: body);

  Future<dynamic> delete(String path, {Map<String, String?>? query}) => _send('DELETE', path, query: query);

  Uri _uri(String path, Map<String, String?>? query) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final uri = Uri.parse('$base$path');
    final params = <String, String>{
      for (final e in (query ?? {}).entries)
        if (e.value != null && e.value!.isNotEmpty) e.key: e.value!,
    };
    return params.isEmpty ? uri : uri.replace(queryParameters: params);
  }

  /// Chave da leitura guardada: caminho + parâmetros em ordem.
  static String cacheKey(Uri uri) {
    final q = uri.queryParameters.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    return q.isEmpty ? uri.path : '${uri.path}?${q.map((e) => '${e.key}=${e.value}').join('&')}';
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String?>? query,
    Object? body,
    String? idempotencyKey,
    Duration? timeout,
  }) async {
    final uri = _uri(path, query);
    final request = http.Request(method, uri);
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (idempotencyKey != null) request.headers['Idempotency-Key'] = idempotencyKey;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final key = method == 'GET' ? cacheKey(uri) : null;
    final hasCache = key != null && (offline?.hasCache(key) ?? false);

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(hasCache ? _cachedTimeout : (timeout ?? _timeout)),
      );
    } catch (e) {
      offline?.markOffline();
      if (hasCache) {
        final text = offline!.cached(key);
        if (text != null) return jsonDecode(text);
      }
      throw ApiException(
        e is TimeoutException
            ? 'O servidor demorou para responder'
            : method == 'GET'
            ? 'Sem conexão com o servidor'
            // Só lançamentos novos e sugestões vão para a fila; o resto precisa do servidor.
            : 'Sem conexão: isso só dá para fazer com o servidor no ar',
        isConnection: true,
      );
    }
    offline?.markOnline();

    final text = utf8.decode(response.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);

    if (response.statusCode == 401 && token != null) onUnauthorized?.call();
    if (response.statusCode >= 400) {
      final message = data is Map && data['error'] is String ? data['error'] as String : 'Erro ${response.statusCode}';
      throw ApiException(message, status: response.statusCode);
    }
    if (key != null) offline?.store(key, text);
    return data;
  }
}
