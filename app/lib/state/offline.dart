import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';

/// Algo feito sem conexão, guardado no celular até o servidor responder.
class PendingOp {
  PendingOp({
    String? id,
    required this.path,
    required this.body,
    required this.label,
    this.amount,
    this.date,
    this.income = false,
    this.where,
    this.acceptSuggestionId,
    DateTime? createdAt,
    this.error,
  }) : id = id ?? _newId(),
       createdAt = createdAt ?? DateTime.now();

  /// Também é a chave de idempotência: reenviar não duplica no servidor.
  final String id;

  /// Sempre POST.
  final String path;
  final Map<String, dynamic> body;

  /// Para mostrar na lista de pendentes.
  final String label;
  final int? amount;
  final String? date;
  final bool income;
  final String? where;

  /// Lançamento criado a partir de uma sugestão (pelo formulário): depois de criar, marca a sugestão como aceita.
  final String? acceptSuggestionId;

  final DateTime createdAt;

  /// O servidor recusou (dados inválidos, por exemplo): fica parado até o usuário tentar de novo ou descartar.
  String? error;

  /// Sugestão que esta operação resolve (some da lista de pendentes enquanto não envia).
  String? get suggestionId {
    if (acceptSuggestionId != null) return acceptSuggestionId;
    final m = RegExp(r'^/suggestions/([^/]+)/(confirm|dismiss)$').firstMatch(path);
    return m?.group(1);
  }

  bool get isDismiss => path.endsWith('/dismiss');

  static String _newId() {
    final r = Random.secure();
    // Avoid `1 << 32`: on web (JS) bit shifts are 32-bit, so it evaluates to 0 and nextInt throws.
    return 'off-${DateTime.now().microsecondsSinceEpoch}-${r.nextInt(0x7FFFFFFF).toRadixString(36)}';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'body': body,
    'label': label,
    'amount': amount,
    'date': date,
    'income': income,
    'where': where,
    'acceptSuggestionId': acceptSuggestionId,
    'createdAt': createdAt.toIso8601String(),
    'error': error,
  };

  factory PendingOp.fromJson(Map<String, dynamic> j) => PendingOp(
    id: j['id'] as String,
    path: j['path'] as String,
    body: Map<String, dynamic>.from(j['body'] as Map),
    label: j['label'] as String,
    amount: j['amount'] as int?,
    date: j['date'] as String?,
    income: j['income'] as bool? ?? false,
    where: j['where'] as String?,
    acceptSuggestionId: j['acceptSuggestionId'] as String?,
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
    error: j['error'] as String?,
  );
}

/// Resultado de [OfflineStore.run]: feito no servidor agora, ou guardado na fila.
class RunResult {
  const RunResult.sent(this.response) : queued = false;
  const RunResult.queued() : queued = true, response = null;
  final bool queued;
  final dynamic response;
}

/// Modo offline: guarda a última resposta de cada leitura (para mostrar sem conexão) e a fila
/// do que foi lançado sem conexão (enviado quando o servidor voltar a responder).
class OfflineStore extends ChangeNotifier {
  static const _kQueue = 'offline.queue';
  static const _kCachePrefix = 'offline.cache:';

  /// Leituras guardadas há mais tempo que isso são descartadas ao abrir o app.
  static const _cacheMaxAge = Duration(days: 45);

  /// O servidor respondeu na última tentativa.
  bool online = true;

  /// Quando a última leitura veio do celular, de quando eram os dados mais antigos mostrados.
  DateTime? staleSince;

  final List<PendingOp> queue = [];
  final Map<String, ({DateTime at, String text})> _cache = {};

  bool _syncing = false;
  bool get syncing => _syncing;

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kQueue);
    if (raw != null) {
      try {
        queue
          ..clear()
          ..addAll([for (final j in jsonDecode(raw) as List) PendingOp.fromJson(Map<String, dynamic>.from(j as Map))]);
      } catch (_) {}
    }
    final limit = DateTime.now().subtract(_cacheMaxAge);
    for (final k in prefs.getKeys().where((k) => k.startsWith(_kCachePrefix))) {
      try {
        final j = jsonDecode(prefs.getString(k)!) as Map<String, dynamic>;
        final at = DateTime.parse(j['at'] as String);
        if (at.isBefore(limit)) {
          await prefs.remove(k);
        } else {
          _cache[k.substring(_kCachePrefix.length)] = (at: at, text: j['text'] as String);
        }
      } catch (_) {
        await prefs.remove(k);
      }
    }
  }

  // ---- leituras -------------------------------------------------------------------------

  bool hasCache(String key) => _cache.containsKey(key);

  /// Resposta guardada para [key]; marca que a tela está mostrando dados antigos.
  String? cached(String key) {
    final c = _cache[key];
    if (c == null) return null;
    if (staleSince == null || c.at.isBefore(staleSince!)) staleSince = c.at;
    notifyListeners();
    return c.text;
  }

  void store(String key, String text) {
    final at = DateTime.now();
    _cache[key] = (at: at, text: text);
    SharedPreferences.getInstance().then(
      (p) => p.setString('$_kCachePrefix$key', jsonEncode({'at': at.toIso8601String(), 'text': text})),
    );
  }

  /// Ao sair da conta: os dados guardados eram do usuário anterior. A fila fica (é trabalho não enviado).
  Future<void> clearCache() async {
    _cache.clear();
    staleSince = null;
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().where((k) => k.startsWith(_kCachePrefix)).toList()) {
      await prefs.remove(k);
    }
  }

  // ---- conexão --------------------------------------------------------------------------

  void markOnline() {
    if (online && staleSince == null) return;
    final wasOffline = !online;
    online = true;
    staleSince = null;
    notifyListeners();
    if (wasOffline) onBackOnline?.call();
  }

  void markOffline() {
    if (!online) return;
    online = false;
    notifyListeners();
  }

  /// Chamado quando o servidor volta a responder (o app envia a fila e recarrega os dados).
  void Function()? onBackOnline;

  // ---- fila -----------------------------------------------------------------------------

  /// Sugestões já decididas no celular, esperando envio: somem da lista de pendentes.
  Set<String> get handledSuggestionIds => {for (final o in queue) ?o.suggestionId};

  /// Lançamentos novos na fila (sem os de sugestões recusadas).
  List<PendingOp> get pendingEntries => [
    for (final o in queue)
      if (!o.isDismiss) o,
  ];

  void enqueue(PendingOp op) {
    queue.add(op);
    _save();
    notifyListeners();
  }

  void discard(PendingOp op) {
    queue.removeWhere((o) => o.id == op.id);
    _save();
    notifyListeners();
  }

  void _save() {
    final text = jsonEncode([for (final o in queue) o.toJson()]);
    SharedPreferences.getInstance().then((p) => p.setString(_kQueue, text));
  }

  /// Executa no servidor; sem conexão (ou se a resposta se perder), guarda na fila.
  /// Erro do servidor (dados inválidos etc.) sobe como [ApiException], como antes.
  Future<RunResult> run(ApiClient api, PendingOp op) async {
    if (!online) {
      enqueue(op);
      return const RunResult.queued();
    }
    try {
      return RunResult.sent(await _execute(api, op));
    } on ApiException catch (e) {
      if (!e.isConnection) rethrow;
      enqueue(op);
      return const RunResult.queued();
    }
  }

  Future<dynamic> _execute(ApiClient api, PendingOp op) async {
    final res = await api.post(op.path, op.body, op.id);
    final s = op.acceptSuggestionId;
    if (s != null) {
      final created = (res is Map ? res['transactions'] as List? : null) ?? const [];
      final txId = created.isEmpty ? null : (created.first as Map)['id'];
      try {
        await api.post('/suggestions/$s/accept', {'transactionId': txId}, '${op.id}:accept');
      } on ApiException catch (e) {
        // Sugestão excluída/inexistente: o lançamento já foi criado, segue.
        if (e.isConnection) rethrow;
      }
    }
    return res;
  }

  /// Envia a fila em ordem. Para no primeiro erro de conexão; erro do servidor fica marcado
  /// na operação (o usuário vê e decide). Retorna quantas foram enviadas.
  Future<int> sync(ApiClient api, {bool retryFailed = false}) async {
    if (_syncing || queue.isEmpty) return 0;
    _syncing = true;
    notifyListeners();
    var sent = 0;
    try {
      for (final op in List.of(queue)) {
        if (op.error != null && !retryFailed) continue;
        try {
          await _execute(api, op);
          queue.remove(op);
          sent++;
        } on ApiException catch (e) {
          if (e.isConnection) break;
          // Sugestão resolvida em outro lugar enquanto isto esperava: nada a fazer.
          if (op.suggestionId != null && op.acceptSuggestionId == null && e.status == 400) {
            queue.remove(op);
          } else {
            op.error = e.message;
          }
        }
        _save();
      }
    } finally {
      _syncing = false;
      notifyListeners();
    }
    return sent;
  }
}
