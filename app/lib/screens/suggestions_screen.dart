import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/notification_reader.dart';
import '../state/offline.dart';
import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'notification_settings_screen.dart';
import 'open_finance_screen.dart';
import 'transaction_form.dart';

/// Onde o lançamento de uma sugestão vai entrar ao aceitar com um toque.
class SuggestionTarget {
  const SuggestionTarget({this.accountId, this.cardId, required this.label, this.guessed = false});
  final String? accountId;
  final String? cardId;
  final String label;

  /// A IA não identificou a conta: vai na primeira conta (o usuário vê antes de aceitar).
  final bool guessed;

  Map<String, dynamic> get body => cardId != null ? {'cardId': cardId} : {'accountId': accountId};
}

/// Cartão identificado (e ativo), conta identificada, ou a primeira conta. Null: precisa editar.
SuggestionTarget? suggestionTarget(SuggestionItem s, Catalog catalog) {
  if (s.cardId != null) {
    final card = catalog.activeCards.where((c) => c.id == s.cardId).firstOrNull;
    return card == null ? null : SuggestionTarget(cardId: card.id, label: card.name);
  }
  final account =
      catalog.activeAccounts.where((a) => a.id == s.accountId).firstOrNull ?? catalog.activeAccounts.firstOrNull;
  if (account == null) return null;
  return SuggestionTarget(accountId: account.id, label: account.name, guessed: account.id != s.accountId);
}

/// O que falta para aceitar com um toque (null: dá para aceitar).
String? missingForAccept(SuggestionItem s, SuggestionTarget? target) {
  if (s.amount == null || s.amount! <= 0) return 'A IA não achou o valor';
  if (s.type != TxType.expense && s.type != TxType.income) return 'Transferência: confira em Editar';
  final m = s.match;
  if (m != null) return m.missing ? 'O lançamento vinculado não existe mais: desvincule' : null;
  if (target == null) return s.cardId != null ? 'Cartão não encontrado no app' : 'Nenhuma conta cadastrada';
  return null;
}

/// O que acontece ao aprovar um vínculo (texto do botão e da confirmação).
String matchApproveText(SuggestionMatch m) => switch (m.kind) {
  SuggestionMatchKind.forecast => 'Abater da previsão',
  SuggestionMatchKind.invoice => 'Pagar a fatura',
  SuggestionMatchKind.transaction => m.pendingBill ? 'Dar baixa' : 'Confirmar',
};

/// Sugestões de lançamento: notificações dos bancos e transações do Open Finance.
/// A IA procura o lançamento futuro que a movimentação é (conta a pagar/receber, previsão, fatura,
/// compra no cartão). "Pendentes": aprovar (baixa no vinculado ou lançamento novo), desvincular,
/// editar ou recusar; nada é feito sem aprovação. "Processadas": o que foi decidido, com desfazer.
class SuggestionsScreen extends StatefulWidget {
  const SuggestionsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SuggestionsScreen()));

  @override
  State<SuggestionsScreen> createState() => _SuggestionsScreenState();
}

class _SuggestionsScreenState extends State<SuggestionsScreen> {
  List<SuggestionItem>? _pending;
  List<SuggestionItem>? _processed;
  bool _aiConfigured = true;
  String? _error;
  String? _busyId;

  late final Catalog _catalog;
  int _seenRevision = -1;

  @override
  void initState() {
    super.initState();
    _catalog = context.read<Catalog>();
    _seenRevision = _catalog.revision;
    _catalog.addListener(_onCatalog);
    _load(flush: true);
  }

  void _onCatalog() {
    if (_catalog.revision == _seenRevision) return;
    _seenRevision = _catalog.revision;
    _load();
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    super.dispose();
  }

  Future<void> _load({bool flush = false}) async {
    // Antes de listar, manda o que estava na fila do celular.
    // Sem esperar demais: a lista abre mesmo se o servidor estiver lento.
    if (flush) await NotificationReader.flush().timeout(const Duration(seconds: 8), onTimeout: () => 0);
    if (!mounted) return;
    final api = context.read<Session>().api;
    try {
      final r = await Future.wait([
        api.get('/suggestions'),
        api.get('/suggestions', query: {'view': 'processed'}),
      ]);
      List<SuggestionItem> items(dynamic j) => [
        for (final i in (j['items'] as List)) SuggestionItem.fromJson(i as Map<String, dynamic>),
      ];
      if (!mounted) return;
      setState(() {
        _pending = items(r[0]);
        _processed = items(r[1]);
        _aiConfigured = r[0]['aiConfigured'] as bool? ?? true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// Chama a API e recarrega. [undoable]: a mensagem ganha um "Desfazer".
  Future<void> _act(
    SuggestionItem s,
    String action,
    String done, {
    Map<String, dynamic>? body,
    bool undoable = false,
  }) async {
    setState(() => _busyId = s.id);
    final messenger = ScaffoldMessenger.of(context);
    final session = context.read<Session>();
    try {
      if (action == 'confirm' || action == 'dismiss') {
        // Aceitar e recusar funcionam sem conexão: ficam na fila e sobem depois.
        final op = PendingOp(
          path: '/suggestions/${s.id}/$action',
          body: body ?? {},
          label: s.description ?? s.merchant ?? s.title ?? 'Lançamento',
          amount: s.amount,
          date: s.date == null ? null : apiDate(s.date!),
          income: s.type == TxType.income,
          where: action == 'confirm' ? suggestionTarget(s, _catalog)?.label : null,
        );
        final run = await session.offline.run(session.api, op);
        if (run.queued) {
          if (!mounted) return;
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text('Sem conexão: $done. Envia quando voltar.'),
                action: SnackBarAction(label: 'Desfazer', onPressed: () => session.offline.discard(op)),
              ),
            );
          return;
        }
      } else {
        await session.api.post('/suggestions/${s.id}/$action', body);
      }
      // Aceitar cria lançamento; desfazer uma baixa muda saldos: recarrega tudo.
      await _catalog.refresh();
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(done),
            action: undoable ? SnackBarAction(label: 'Desfazer', onPressed: () => _undo(s)) : null,
          ),
        );
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _undo(SuggestionItem s) async {
    try {
      await context.read<Session>().api.post('/suggestions/${s.id}/undo');
      await _catalog.refresh();
      if (mounted) showSnack(context, 'Voltou para as sugestões');
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    }
  }

  Future<void> _accept(SuggestionItem s, SuggestionTarget? target) {
    final m = s.match;
    if (m != null) {
      // Vínculo: o servidor usa a conta/cartão da sugestão ou do vinculado.
      final done = switch (m.kind) {
        SuggestionMatchKind.forecast => 'Abatido da previsão: ${m.description}',
        SuggestionMatchKind.invoice => 'Pagamento lançado: ${m.description}',
        SuggestionMatchKind.transaction => m.pendingBill ? 'Baixa dada: ${m.description}' : 'Confirmado: ${m.description}',
      };
      return _act(s, 'confirm', done, body: const {}, undoable: true);
    }
    return _act(s, 'confirm', 'Lançado: ${s.description ?? s.merchant ?? 'lançamento'}', body: target!.body, undoable: true);
  }

  Future<void> _unlink(SuggestionItem s) => _act(s, 'unlink', 'Desvinculado: vai virar um lançamento novo');

  Future<void> _edit(SuggestionItem s) async {
    final saved = await TransactionForm.open(context, suggestion: s);
    if (saved == true) await _load();
  }

  Future<void> _undoAccepted(SuggestionItem s) async {
    final name = s.transactionDescription ?? s.description ?? 'Lançamento';
    // Vinculado a um lançamento que já existia: ele só volta a ser como era (não é excluído).
    final linked = s.match?.kind == SuggestionMatchKind.transaction;
    final ok = await confirm(
      context,
      title: linked ? 'Desfazer aprovação?' : 'Desfazer lançamento?',
      message: linked
          ? '"$name" volta a ser como era antes (status, data e valor) e a sugestão volta para as pendentes.'
          : '"$name" será excluído (com todas as parcelas) e a sugestão volta para as pendentes.',
      confirmLabel: 'Desfazer',
      destructive: !linked,
    );
    if (ok && mounted) {
      await _act(s, 'undo', linked ? 'Aprovação desfeita; voltou para as sugestões' : 'Lançamento excluído; voltou para as sugestões');
    }
  }

  /// Pendentes, sem as já decididas no celular que esperam envio (fila offline).
  List<SuggestionItem> _visible(BuildContext context) {
    final handled = context.watch<OfflineStore>().handledSuggestionIds;
    return [
      for (final s in _pending ?? const <SuggestionItem>[])
        if (!handled.contains(s.id)) s,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Sugestões'),
          actions: [
            IconButton(
              tooltip: 'Open Finance',
              onPressed: () async {
                await OpenFinanceScreen.open(context);
                if (mounted) await _load();
              },
              icon: const Icon(Icons.account_balance_outlined),
            ),
            IconButton(
              tooltip: 'Configurar leitura de notificações',
              onPressed: () => NotificationSettingsScreen.open(context),
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: _visible(context).isEmpty ? 'Pendentes' : 'Pendentes (${_visible(context).length})'),
              const Tab(text: 'Processadas'),
            ],
          ),
        ),
        body: _error != null && _pending == null
            ? ErrorView(message: _error!, onRetry: _load)
            : _pending == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(children: [_pendingList(), _processedList()]),
      ),
    );
  }

  Widget _pendingList() {
    final items = _visible(context);
    final catalog = context.watch<Catalog>();
    return RefreshIndicator(
      onRefresh: () => _load(flush: true),
      child: ListView(
        padding: const EdgeInsets.only(top: 6, bottom: 32),
        children: [
          if (!_aiConfigured)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('A IA não está configurada no servidor (AI_API_KEY): as notificações ficam com erro.'),
            ),
          if (items.isEmpty)
            EmptyView(
              icon: Icons.mark_email_read_outlined,
              message: NotificationReader.supported
                  ? 'Nenhuma sugestão. O que o banco movimentar (notificação ou Open Finance) aparece aqui '
                        'para você aprovar, já ligado à conta a pagar ou receber quando existir.'
                  : 'Nenhuma sugestão. O que chegar pelo Open Finance (ou pelas notificações, no Android) '
                        'aparece aqui para você aprovar.',
            ),
          for (final s in items)
            if (s.status == SuggestionStatus.error)
              _SuggestionCard(
                s: s,
                busy: _busyId == s.id,
                actions: [
                  TextButton(
                    onPressed: () => _act(s, 'dismiss', 'Recusada', undoable: true),
                    child: const Text('Recusar'),
                  ),
                  FilledButton.tonal(
                    onPressed: () => _act(s, 'retry', 'Notificação processada de novo'),
                    child: const Text('Tentar de novo'),
                  ),
                ],
              )
            else
              _pendingCard(s, suggestionTarget(s, catalog)),
        ],
      ),
    );
  }

  Widget _pendingCard(SuggestionItem s, SuggestionTarget? target) {
    final missing = missingForAccept(s, target);
    final m = s.match;
    if (m != null) {
      // Vinculado pela IA: aprovar dá baixa/abate/paga; desvincular vira lançamento novo.
      return _SuggestionCard(
        s: s,
        busy: _busyId == s.id,
        missing: missing,
        actions: [
          TextButton(
            key: ValueKey('dismiss-${s.id}'),
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
            onPressed: () => _act(s, 'dismiss', 'Recusada', undoable: true),
            child: const Text('Recusar'),
          ),
          OutlinedButton.icon(
            key: ValueKey('unlink-${s.id}'),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: () => _unlink(s),
            icon: const Icon(Icons.link_off, size: 18),
            label: const Text('Desvincular'),
          ),
          FilledButton.icon(
            key: ValueKey('accept-${s.id}'),
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: missing == null ? () => _accept(s, target) : null,
            icon: const Icon(Icons.check, size: 18),
            label: Text(matchApproveText(m), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
        actionFlex: const [3, 4, 4],
      );
    }
    return _SuggestionCard(
      s: s,
      busy: _busyId == s.id,
      target: target,
      missing: missing,
      actions: [
        TextButton(
          key: ValueKey('dismiss-${s.id}'),
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
          onPressed: () => _act(s, 'dismiss', 'Recusada', undoable: true),
          child: const Text('Recusar'),
        ),
        OutlinedButton.icon(
          key: ValueKey('edit-${s.id}'),
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: () => _edit(s),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Editar'),
        ),
        FilledButton.icon(
          key: ValueKey('accept-${s.id}'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: missing == null ? () => _accept(s, target!) : null,
          icon: const Icon(Icons.check, size: 18),
          label: const Text('Aceitar'),
        ),
      ],
      // Os três lado a lado; "Aceitar" maior, que é o toque mais comum.
      actionFlex: const [3, 3, 4],
    );
  }

  Widget _processedList() {
    final items = _processed!;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(top: 6, bottom: 32),
        children: [
          if (items.isEmpty) const EmptyView(icon: Icons.history, message: 'Nada processado nos últimos 30 dias.'),
          for (final s in items)
            _SuggestionCard(
              s: s,
              busy: _busyId == s.id,
              actions: [
                if (s.status == SuggestionStatus.accepted)
                  TextButton(
                    onPressed: () => _undoAccepted(s),
                    child: Text(
                      s.match?.kind == SuggestionMatchKind.transaction ? 'Desfazer aprovação' : 'Desfazer lançamento',
                    ),
                  )
                else
                  TextButton(
                    onPressed: () => _act(
                      s,
                      'undo',
                      s.status == SuggestionStatus.autoPaid
                          ? 'Baixa desfeita: o lançamento voltou a pendente'
                          : 'Voltou para as sugestões',
                    ),
                    child: Text(s.status == SuggestionStatus.autoPaid ? 'Desfazer baixa' : 'Voltar para sugestões'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Resumo de uma sugestão: o lançamento como vai ficar (nome, valor, data, conta/cartão,
/// categoria) em destaque; a notificação original fica recolhida.
class _SuggestionCard extends StatefulWidget {
  const _SuggestionCard({
    required this.s,
    required this.busy,
    required this.actions,
    this.target,
    this.missing,
    this.actionFlex,
  });
  final SuggestionItem s;
  final bool busy;
  final List<Widget> actions;

  /// Pendente: onde vai entrar ao aceitar.
  final SuggestionTarget? target;

  /// Pendente: por que não dá para aceitar com um toque.
  final String? missing;

  /// Botões numa linha só, com estas larguras relativas (sem: alinhados à direita).
  final List<int>? actionFlex;

  @override
  State<_SuggestionCard> createState() => _SuggestionCardState();
}

class _SuggestionCardState extends State<_SuggestionCard> {
  bool _showText = false;

  SuggestionItem get s => widget.s;
  bool get _isPending => s.status == SuggestionStatus.pending;

  String _statusText() => switch (s.status) {
    SuggestionStatus.pending => s.reason ?? 'Não encontrado no app',
    SuggestionStatus.error => 'Erro: ${s.reason ?? 'não processada'}',
    SuggestionStatus.autoPaid => 'Baixa automática: ${s.transactionDescription ?? 'lançamento'} marcado como pago',
    SuggestionStatus.alreadyExists => 'Já existia: ${s.transactionDescription ?? 'lançamento'}',
    SuggestionStatus.duplicate => s.reason ?? 'Mesma movimentação da outra origem',
    SuggestionStatus.ignored => 'Ignorada: ${s.reason ?? 'não é movimentação'}',
    SuggestionStatus.accepted => switch (s.match?.kind) {
      SuggestionMatchKind.transaction => 'Aprovada: ${s.transactionDescription ?? s.match!.description} (vinculado)',
      SuggestionMatchKind.forecast => 'Lançado abatendo a previsão ${s.match!.description}',
      SuggestionMatchKind.invoice => 'Pagamento lançado: ${s.match!.description}',
      null => 'Lançamento criado${s.transactionDescription == null ? '' : ': ${s.transactionDescription}'}',
    },
    SuggestionStatus.dismissed => 'Recusada',
  };

  /// "Vinculado a": o lançamento que a IA achou, com o motivo (pendente).
  Widget _matchBox(BuildContext context, SuggestionMatch m) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final what = switch (m.kind) {
      SuggestionMatchKind.forecast => 'Previsão',
      SuggestionMatchKind.invoice => 'Fatura',
      SuggestionMatchKind.transaction => switch (m.status) {
        'PENDING' => 'A pagar/receber',
        _ => s.cardId != null ? 'Compra já lançada' : 'Já lançado (pago)',
      },
    };
    final details = [
      what,
      if (m.amount > 0) m.kind == SuggestionMatchKind.forecast ? 'resta ${money(m.amount)}' : money(m.amount),
      if (m.date != null) (m.pendingBill ? 'vence ${shortDate(m.date!)}' : shortDate(m.date!)),
    ].join(' · ');
    final diff = m.kind == SuggestionMatchKind.transaction && m.amount > 0 && s.amount != null && s.amount != m.amount;
    final unsure = m.confidence != null && m.confidence! < 0.6;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: m.missing ? scheme.error : scheme.primary.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Vinculado a: ${m.description}',
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(details, style: muted),
          if (diff && m.pendingBill)
            Text('Ao dar baixa, o valor passa a ${money(s.amount!)} (o que o banco movimentou)', style: muted),
          if (m.reason != null) Text('IA: ${m.reason}', style: muted?.copyWith(fontStyle: FontStyle.italic)),
          if (unsure) Text('A IA não teve certeza: confira antes de aprovar', style: muted?.copyWith(color: scheme.tertiary)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = FinanceColors.of(context);
    final catalog = context.watch<Catalog>();
    final target = widget.target;
    final where =
        target?.label ??
        (s.cardId != null
            ? catalog.card(s.cardId)?.name
            : s.accountId != null
            ? catalog.account(s.accountId)?.name
            : null);
    final category = catalog.categories.where((c) => c.id == s.categoryId).firstOrNull;
    final income = s.type == TxType.income;
    final color = income ? colors.income : colors.expense;
    final title = s.description ?? s.merchant ?? s.title ?? s.appName ?? s.app;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    // O nome cru só aparece se for diferente do que vai ficar no lançamento.
    final showRaw = s.merchant != null && s.merchant!.trim().toLowerCase() != title.trim().toLowerCase();
    // Confiança da categoria (com vínculo, a categoria é a do lançamento vinculado).
    final unsure = _isPending && s.match == null && s.confidence != null && s.confidence! < 0.6;

    Widget fact(IconData icon, String text, {Color? tint, String? hint}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: tint ?? scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            hint == null ? text : '$text · $hint',
            style: muted?.copyWith(color: tint),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(
                  icon: category != null
                      ? categoryIcon(category.icon)
                      : s.cardId != null
                      ? Icons.credit_card
                      : Icons.notifications_outlined,
                  color: category != null ? hexColor(category.color) : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                      Text(category?.name ?? 'Sem categoria', style: muted),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (s.amount != null)
                  Text(
                    '${income ? '+' : '-'}${money(s.amount!)}',
                    style: SewFonts.mono(
                      theme.textTheme.titleMedium,
                    ).copyWith(color: color, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                if (s.date != null) fact(Icons.event_outlined, '${shortDate(s.date!)}/${s.date!.year}'),
                if (where != null)
                  fact(
                    s.cardId != null ? Icons.credit_card : Icons.account_balance_outlined,
                    where,
                    hint: target?.guessed == true ? 'conta padrão' : null,
                  ),
                if (s.installments != null && s.installments! >= 2)
                  fact(Icons.view_week_outlined, '${s.installments}x'),
              ],
            ),
            if (showRaw) ...[const SizedBox(height: 4), fact(Icons.storefront_outlined, 'No banco: ${s.merchant}')],
            if (unsure) ...[
              const SizedBox(height: 4),
              fact(Icons.help_outline, 'A IA não teve certeza: confira antes de aceitar', tint: scheme.tertiary),
            ],
            if (_isPending && s.match != null) ...[const SizedBox(height: 8), _matchBox(context, s.match!)],
            if (widget.missing != null) ...[
              const SizedBox(height: 4),
              fact(
                Icons.info_outline,
                s.match != null ? widget.missing! : '${widget.missing}: use Editar',
                tint: scheme.error,
              ),
            ],
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _showText = !_showText),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          s.openFinance ? Icons.account_balance_outlined : Icons.notifications_none,
                          size: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            s.openFinance
                                ? 'Open Finance · ${s.appName ?? 'banco'}${s.title == null ? '' : ' · ${s.title}'}'
                                : '${s.appName ?? s.app}${s.title == null ? '' : ' · ${s.title}'}',
                            style: muted,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          _showText ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    Text(
                      s.text,
                      style: theme.textTheme.bodySmall,
                      maxLines: _showText ? 12 : 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
            if (!_isPending) ...[
              const SizedBox(height: 6),
              Text(
                _statusText(),
                style: muted?.copyWith(color: s.status == SuggestionStatus.error ? scheme.error : null),
              ),
            ] else if (s.reason != null) ...[
              const SizedBox(height: 6),
              Text(s.reason!, style: muted),
            ],
            const SizedBox(height: 4),
            if (widget.busy)
              const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
            else if (widget.actionFlex != null)
              Row(
                children: [
                  for (var i = 0; i < widget.actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(flex: widget.actionFlex![i], child: widget.actions[i]),
                  ],
                ],
              )
            else if (widget.actions.isNotEmpty)
              OverflowBar(alignment: MainAxisAlignment.end, spacing: 8, children: widget.actions),
          ],
        ),
      ),
    );
  }
}
