import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/new_transaction_fab.dart';
import '../widgets/offline_bar.dart';
import '../widgets/stitch.dart';
import '../widgets/tag_picker.dart';
import 'card_detail_screen.dart';
import 'categories_screen.dart';
import 'settings_screen.dart';
import 'transaction_form.dart';

/// Lançamentos do mês agrupados por dia, com o saldo das contas no fim de cada dia.
class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  TransactionsPage? _page;
  TransactionsPage? _nextPage;
  int _loadSeq = 0;
  Set<String> _accountFilter = {};
  Set<String> _tagFilter = {};
  bool _includeCards = true;
  late bool _includeForecasts;
  late bool _forecastDefault;

  bool _loading = true;
  String? _error;
  String? _busyId;
  bool _scrollToToday = true;
  final _todayKey = GlobalKey();
  final _scroll = ScrollController();
  late final Catalog _catalog;
  late final AppSettings _settings;
  late CardDateView _cardDateView;
  int _seenRevision = -1;

  @override
  void initState() {
    super.initState();
    _catalog = context.read<Catalog>();
    _seenRevision = _catalog.revision;
    _catalog.addListener(_onCatalog);
    _settings = context.read<AppSettings>();
    _cardDateView = _settings.cardDateView;
    _forecastDefault = _includeForecasts = _settings.includeForecasts;
    _settings.addListener(_onSettings);
    final fav = _settings.defaultFilter;
    if (fav != null) {
      _setFilters(fav);
      _settings.setCardDateView(fav.cardDateView); // o listener ignora: _cardDateView já é este
    }
    _load();
  }

  /// Copia os filtros de um favorito para a tela (sem recarregar).
  void _setFilters(FilterFavorite f) {
    final known = _catalog.accounts.map((a) => a.id).toSet();
    final knownTags = _catalog.tags.map((t) => t.id).toSet();
    // Conta ou tag excluída depois de salvar o favorito: some do filtro.
    _accountFilter = known.isEmpty ? {...f.accountIds} : f.accountIds.intersection(known);
    _tagFilter = knownTags.isEmpty ? {...f.tagIds} : f.tagIds.intersection(knownTags);
    _includeCards = f.includeCards;
    _cardDateView = f.cardDateView;
    _includeForecasts = f.includeForecasts;
  }

  FilterFavorite? get _activeFavorite => _settings.filterFavorites
      .where(
        (f) => f.matches(
          accountIds: _accountFilter,
          tagIds: _tagFilter,
          includeCards: _includeCards,
          cardDateView: _cardDateView,
          includeForecasts: _includeForecasts,
        ),
      )
      .firstOrNull;

  void _applyFavorite(FilterFavorite? f) {
    setState(() {
      if (f != null) {
        _setFilters(f);
      } else {
        _accountFilter = {};
        _tagFilter = {};
        _includeCards = true;
        _includeForecasts = _forecastDefault;
      }
    });
    if (f != null) _settings.setCardDateView(f.cardDateView);
    _load();
  }

  Future<String?> _askFavoriteName({String initial = ''}) async {
    final ctl = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(initial.isEmpty ? 'Salvar filtro favorito' : 'Renomear favorito'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nome', hintText: 'Ex.: Só Nubank, Viagem…'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Salvar')),
        ],
      ),
    );
    ctl.dispose();
    final t = name?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  /// Salva os filtros que estão aplicados como um favorito novo.
  Future<void> _saveFavorite() async {
    final name = await _askFavoriteName();
    if (name == null) return;
    await _settings.saveFilterFavorite(
      FilterFavorite(
        id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        name: name,
        accountIds: {..._accountFilter},
        tagIds: {..._tagFilter},
        includeCards: _includeCards,
        cardDateView: _cardDateView,
        includeForecasts: _includeForecasts,
      ),
    );
    if (mounted) _snack('Favorito "$name" salvo');
  }

  Future<void> _manageFavorite(FilterFavorite f) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(f.name, style: Theme.of(ctx).textTheme.titleMedium),
              subtitle: Text(_describeFavorite(f)),
            ),
            ListTile(
              leading: Icon(f.isDefault ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(f.isDefault ? 'Não abrir mais com este filtro' : 'Abrir a lista com este filtro'),
              onTap: () => Navigator.pop(ctx, 'default'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Renomear'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.update),
              title: const Text('Trocar pelos filtros atuais'),
              onTap: () => Navigator.pop(ctx, 'replace'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
              title: const Text('Excluir favorito'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    switch (action) {
      case 'default':
        await _settings.setDefaultFilter(f.isDefault ? null : f.id);
      case 'rename':
        final name = await _askFavoriteName(initial: f.name);
        if (name != null) await _settings.saveFilterFavorite(f.copyWith(name: name));
      case 'replace':
        await _settings.saveFilterFavorite(
          FilterFavorite(
            id: f.id,
            name: f.name,
            accountIds: {..._accountFilter},
            tagIds: {..._tagFilter},
            includeCards: _includeCards,
            cardDateView: _cardDateView,
            includeForecasts: _includeForecasts,
            isDefault: f.isDefault,
          ),
        );
      case 'delete':
        await _settings.removeFilterFavorite(f.id);
    }
  }

  String _describeFavorite(FilterFavorite f) {
    final parts = <String>[
      f.accountIds.isEmpty
          ? 'Todas as contas'
          : f.accountIds.map((id) => _catalog.account(id)?.name).whereType<String>().join(', '),
      if (f.tagIds.isNotEmpty)
        f.tagIds.map((id) => _catalog.tag(id)?.name).whereType<String>().map((n) => '#$n').join(' '),
      f.cardDateView == CardDateView.invoice ? 'cartão pela fatura' : 'cartão pela compra',
      if (f.cardDateView == CardDateView.purchase && !f.includeCards) 'sem compras no cartão',
      f.includeForecasts ? 'com previsões' : 'sem previsões',
    ];
    return parts.where((p) => p.isNotEmpty).join(' · ');
  }

  /// Mudou a visão das compras no cartão ou o padrão de "Considerar previsões".
  void _onSettings() {
    var changed = false;
    if (_settings.cardDateView != _cardDateView) {
      _cardDateView = _settings.cardDateView;
      changed = true;
    }
    if (_settings.includeForecasts != _forecastDefault) {
      _forecastDefault = _includeForecasts = _settings.includeForecasts;
      changed = true;
    }
    if (changed) _load();
  }

  /// Algo mudou (lançamento, pagamento, conta...): recarrega os saldos.
  void _onCatalog() {
    if (_catalog.revision == _seenRevision) return;
    _seenRevision = _catalog.revision;
    _clearCache();
    _load();
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    _settings.removeListener(_onSettings);
    _scroll.dispose();
    super.dispose();
  }

  // Cache em memória dos meses já vistos (por filtros + mês): voltar para um
  // mês recém-visitado é instantâneo. Qualquer mudança nos dados limpa tudo.
  final _cache = <String, ({DateTime at, TransactionsPage page})>{};
  final _inflight = <String, Future<TransactionsPage>>{};
  int _cacheGen = 0;
  static const _cacheTtl = Duration(minutes: 5);
  static const _cacheMax = 14;

  String _key(DateTime m) {
    final acc = _accountFilter.toList()..sort();
    final tags = _tagFilter.toList()..sort();
    return '${acc.join(',')}|${tags.join(',')}|$_includeCards|${_cardDateView.name}|$_includeForecasts|${m.year}-${m.month}';
  }

  TransactionsPage? _cached(DateTime m) {
    final key = _key(m);
    final e = _cache[key];
    if (e == null) return null;
    if (DateTime.now().difference(e.at) > _cacheTtl) {
      _cache.remove(key);
      return null;
    }
    return e.page;
  }

  void _clearCache() {
    _cache.clear();
    _inflight.clear();
    _cacheGen++;
  }

  /// Busca um mês (do cache, de uma busca já em andamento ou da API).
  Future<TransactionsPage> _fetchMonth(DateTime m) {
    final hit = _cached(m);
    if (hit != null) return Future.value(hit);
    final key = _key(m);
    final running = _inflight[key];
    if (running != null) return running;
    final gen = _cacheGen;
    final api = context.read<Session>().api;
    final f = api
        .get(
          '/transactions',
          query: {
            'from': apiDate(DateTime(m.year, m.month, 1)),
            'to': apiDate(DateTime(m.year, m.month + 1, 0)),
            'accountIds': _accountFilter.join(','),
            'tagIds': _tagFilter.join(','),
            'includeCards': '$_includeCards',
            'cardDate': _cardDateView.name,
            'forecasts': '$_includeForecasts',
          },
        )
        .then((d) {
          final p = TransactionsPage.fromJson(d as Map<String, dynamic>);
          if (gen == _cacheGen) {
            _cache[key] = (at: DateTime.now(), page: p);
            while (_cache.length > _cacheMax) {
              _cache.remove(_cache.keys.first);
            }
          }
          return p;
        })
        .whenComplete(() {
          if (gen == _cacheGen) _inflight.remove(key);
        });
    _inflight[key] = f;
    return f;
  }

  /// Em segundo plano, deixa o mês seguinte (que também alimenta o detalhe do
  /// totalizador) e o anterior prontos. Falhas são ignoradas.
  Future<void> _prefetchAround(DateTime m, int seq) async {
    final next = DateTime(m.year, m.month + 1);
    for (final t in [next, DateTime(m.year, m.month - 1)]) {
      if (!mounted || seq != _loadSeq) return;
      try {
        final p = await _fetchMonth(t);
        if (!mounted || seq != _loadSeq) return;
        if (t == next) setState(() => _nextPage = p);
      } catch (_) {}
    }
  }

  void _showPage(DateTime month, TransactionsPage page) {
    setState(() {
      _page = page;
      _nextPage = _cached(DateTime(month.year, month.month + 1));
      _error = null;
      _loading = false;
    });
    if (_scrollToToday) {
      _scrollToToday = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToToday());
    }
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    final month = _month;
    final hit = _cached(month);
    if (hit != null) {
      _showPage(month, hit);
      _prefetchAround(month, seq);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _fetchMonth(month);
      if (!mounted || seq != _loadSeq) return;
      _showPage(month, page);
      _prefetchAround(month, seq);
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _loading = false);
      if (_page == null) {
        setState(() => _error = e.toString());
      } else {
        _snack(e.toString());
      }
    }
  }

  void _jumpToToday() {
    final ctx = _todayKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: 0.02, duration: const Duration(milliseconds: 250));
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  void _changeMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
    _scrollToToday = true;
    _load();
  }

  void _goToCurrentMonth() {
    final now = DateTime.now();
    if (_month.year == now.year && _month.month == now.month) {
      _jumpToToday();
      return;
    }
    setState(() => _month = DateTime(now.year, now.month));
    _scrollToToday = true;
    _load();
  }

  void _snack(String message) => showSnack(context, message);

  Future<void> _togglePaid(TxItem t) async {
    setState(() => _busyId = t.id);
    try {
      await context.read<Session>().api.patch('/transactions/${t.id}/status', {'status': t.paid ? 'PENDING' : 'PAID'});
      await _catalog.refresh(); // recarrega esta lista e os saldos das contas
      // A API passa o lançamento pago em outro dia para hoje (e devolve a data ao desmarcar).
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final day = DateTime(t.date.year, t.date.month, t.date.day);
      if (!t.paid && day != today && mounted) _snack('Pago hoje: saiu de ${shortDate(day)} para ${shortDate(today)}');
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _forecastAction(TxItem t, String action) async {
    if (action == 'realize') {
      await TransactionForm.open(context, abate: t);
      return;
    }
    setState(() => _busyId = t.id);
    try {
      await context.read<Session>().api.patch('/transactions/${t.id}/forecast-state', {
        'state': action == 'close' ? 'CLOSED' : 'OPEN',
      });
      await _catalog.refresh();
      _snack(action == 'close' ? 'Previsão encerrada' : 'Previsão reaberta');
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _payInvoice(InvoiceItem inv) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pagar fatura'),
        content: Text(
          '${inv.description}\n'
          'Valor: ${money(inv.remaining)}\n'
          'Conta: ${inv.account?.name ?? '-'}\n'
          'Data do pagamento: hoje',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pagar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busyId = inv.id);
    try {
      await context.read<Session>().api.post('/invoices/${inv.id}/payments');
      await _catalog.refresh();
      _snack('Pagamento da fatura lançado');
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _openFilters() async {
    final result = await showModalBottomSheet<_FilterResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(
        accounts: _catalog.activeAccounts,
        tags: _catalog.tags,
        favorites: _settings.filterFavorites,
        selectedTags: _tagFilter,
        selected: _accountFilter,
        includeCards: _includeCards,
        cardDateView: _cardDateView,
        includeForecasts: _includeForecasts,
        forecastDefault: _forecastDefault,
      ),
    );
    if (result == null) return;
    setState(() {
      _accountFilter = result.accounts;
      _includeCards = result.includeCards;
      _cardDateView = result.cardDateView; // antes de salvar, para o listener não recarregar de novo
      _includeForecasts = result.includeForecasts;
      _tagFilter = result.tags;
    });
    _settings.setCardDateView(result.cardDateView);
    _load();
    if (result.saveAsFavorite) await _saveFavorite();
  }

  /// Atalhos para os filtros favoritos, logo abaixo da barra.
  Widget _favoritesBar(List<FilterFavorite> favorites) {
    final active = _activeFavorite;
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          for (final f in favorites)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onLongPress: () => _manageFavorite(f),
                child: FilterChip(
                  key: ValueKey('fav-${f.id}'),
                  avatar: Icon(
                    f.isDefault ? Icons.push_pin : (f == active ? Icons.star : Icons.star_outline),
                    size: 18,
                    color: scheme.secondary,
                  ),
                  showCheckmark: false,
                  label: Text(f.name),
                  tooltip: '${_describeFavorite(f)}\nToque e segure para editar',
                  selected: f == active,
                  onSelected: (v) => _applyFavorite(v ? f : null),
                ),
              ),
            ),
          if (active == null &&
              (_accountFilter.isNotEmpty ||
                  _tagFilter.isNotEmpty ||
                  !_includeCards ||
                  _includeForecasts != _forecastDefault))
            ActionChip(
              avatar: const Icon(Icons.star_border, size: 18),
              label: const Text('Favoritar filtro'),
              onPressed: _saveFavorite,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final catalog = context.watch<Catalog>();
    final filtered =
        _accountFilter.isNotEmpty || _tagFilter.isNotEmpty || !_includeCards || _includeForecasts != _forecastDefault;
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: _MonthSwitcher(
          month: _month,
          onPrevious: () => _changeMonth(-1),
          onNext: () => _changeMonth(1),
          onTapTitle: _goToCurrentMonth,
        ),
        leading: IconButton(
          tooltip: 'Filtros',
          onPressed: catalog.activeAccounts.isEmpty ? null : _openFilters,
          icon: Badge(isLabelVisible: filtered, child: const Icon(Icons.filter_list)),
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Menu',
            onSelected: (v) {
              if (v == 'categories') CategoriesScreen.open(context);
              if (v == 'settings') SettingsScreen.open(context);
              if (v == 'logout') session.logout();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'settings',
                child: ListTile(
                  leading: Icon(Icons.settings_outlined),
                  title: Text('Configurações'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'categories',
                child: ListTile(
                  leading: Icon(Icons.label_outline),
                  title: Text('Categorias'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Sair'),
                  subtitle: session.userName == null ? null : Text(session.userName!),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _buildBody(),
      floatingActionButton: const NewTransactionFab(),
    );
  }

  Widget _buildBody() {
    final page = _page;
    if (page == null) {
      if (_error != null) {
        return ErrorView(message: _error!, onRetry: _load);
      }
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: SingleChildScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: 2, child: _loading ? const LinearProgressIndicator() : null),
            if (context.watch<AppSettings>().filterFavorites case final favs when favs.isNotEmpty) _favoritesBar(favs),
            if (_tagFilter.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final id in _tagFilter)
                      if (_catalog.tag(id) case final t?)
                        InputChip(
                          label: Text('#${t.name}'),
                          visualDensity: VisualDensity.compact,
                          onDeleted: () {
                            setState(() => _tagFilter = {..._tagFilter}..remove(id));
                            _load();
                          },
                        ),
                  ],
                ),
              ),
            _SummaryCard(page: page, next: _nextPage),
            const PendingSection(),
            if (page.days.every((d) => d.items.isEmpty))
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Nenhum ponto dado neste mês ainda.',
                  textAlign: TextAlign.center,
                  style: SewFonts.display(
                    TextStyle(
                      fontSize: 16,
                      fontStyle: FontStyle.italic,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            for (final day in page.days) ...[
              _DayHeader(
                key: sameDay(day.date, page.today) ? _todayKey : null,
                day: day,
                isToday: sameDay(day.date, page.today),
              ),
              for (final item in day.items)
                switch (item) {
                  TxItem t => _TxTile(
                    tx: t,
                    busy: _busyId == t.id,
                    onTogglePaid: () => _togglePaid(t),
                    onForecastAction: (a) => _forecastAction(t, a),
                    onTap: () => TransactionForm.open(context, existing: t),
                  ),
                  InvoiceItem i => _InvoiceTile(
                    invoice: i,
                    busy: _busyId == i.id,
                    onPay: () => _payInvoice(i),
                    onTap: i.card == null
                        ? null
                        : () => CardDetailScreen.open(context, cardId: i.card!.id, invoiceId: i.id),
                  ),
                },
              if (day.items.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Text(
                    'Nada por aqui hoje.',
                    style: SewFonts.display(
                      TextStyle(fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MonthSwitcher extends StatelessWidget {
  const _MonthSwitcher({required this.month, required this.onPrevious, required this.onNext, required this.onTapTitle});

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onTapTitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(tooltip: 'Mês anterior', onPressed: onPrevious, icon: const Icon(Icons.chevron_left)),
        Flexible(
          child: TextButton(
            onPressed: onTapTitle,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                monthTitle(month),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 20),
                maxLines: 1,
              ),
            ),
          ),
        ),
        IconButton(tooltip: 'Próximo mês', onPressed: onNext, icon: const Icon(Icons.chevron_right)),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.page, this.next});

  final TransactionsPage page;
  final TransactionsPage? next;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final caps = muted?.copyWith(letterSpacing: 1.1, fontWeight: FontWeight.w600);

    Widget stat(String label, int value, Color? color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: caps),
          const SizedBox(height: 4),
          Amount(
            value,
            color: color,
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );

    Widget balance(String label, String hint, int value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: caps),
          const SizedBox(height: 2),
          HeroAmount(value),
          Text(hint, style: muted),
        ],
      ),
    );

    return StitchedCard(
      child: Column(
        children: [
          Row(
            children: [
              balance('Realizado', 'só o que já foi pago', page.closing.realized),
              const SizedBox(width: 12),
              balance('Previsto', 'pagos + pendentes', page.closing.projected),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Saldo das contas no fim do mês', style: muted?.copyWith(fontStyle: FontStyle.italic)),
          ),
          if (next != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  _Tag(
                    'Fim do mês seguinte: ${money(next!.closing.projected)} previsto',
                    icon: Icons.insights_outlined,
                    color: theme.colorScheme.tertiary,
                  ),
                  _Tag(
                    '${money(next!.closing.projected - next!.opening.projected)} só no período',
                    color: theme.colorScheme.tertiary,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          const Stitch(),
          const SizedBox(height: 14),
          Row(
            children: [
              stat('Receitas', page.income, colors.income),
              stat('Despesas', page.expense, colors.expense),
              stat('No cartão', page.cardExpense, null),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({super.key, required this.day, required this.isToday});

  final DayGroup day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = FinanceColors.of(context);
    final label = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    final value = theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600);

    Widget line(String text, int cents) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, style: label),
        const SizedBox(width: 6),
        Amount(cents, style: value),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(top: 10),
      color: isToday ? colors.accent.withValues(alpha: 0.08) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          dayTitle(day.date),
                          style: SewFonts.display(
                            TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: scheme.onSurface,
                            ),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isToday) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            'Hoje',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSecondary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [line('realizado', day.balance.realized), line('previsto', day.balance.projected)],
                ),
              ],
            ),
          ),
          Stitch(indent: 16, endIndent: 16, color: isToday ? colors.accent : null),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.icon, this.color});

  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: c);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 12, color: c), const SizedBox(width: 3)],
        Flexible(
          child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class _TxTile extends StatelessWidget {
  const _TxTile({required this.tx, required this.busy, required this.onTogglePaid, this.onForecastAction, this.onTap});

  final TxItem tx;
  final bool busy;
  final VoidCallback onTogglePaid;

  /// Previsão: 'realize' (lançar o valor real), 'close' (encerrar) ou 'reopen'.
  final ValueChanged<String>? onForecastAction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final scheme = theme.colorScheme;

    final amountColor = switch (tx.type) {
      TxType.income => colors.income,
      TxType.expense => colors.expense,
      TxType.transfer => scheme.onSurface,
    };
    final icon = tx.type == TxType.transfer ? Icons.swap_horiz : categoryIcon(tx.category?.icon);
    final iconColor = tx.type == TxType.transfer ? scheme.secondary : hexColor(tx.category?.color);

    final tags = <Widget>[
      if (tx.card != null)
        _Tag(
          tx.invoiceDueDate == null ? tx.card!.name : '${tx.card!.name} · fatura ${shortDate(tx.invoiceDueDate!)}',
          icon: Icons.credit_card,
        )
      else if (tx.type == TxType.transfer)
        _Tag('${tx.account?.name ?? '?'} → ${tx.toAccount?.name ?? '?'}', icon: Icons.account_balance_outlined)
      else if (tx.account != null)
        _Tag(tx.account!.name, icon: Icons.account_balance_outlined),
      if (tx.isForecast) _Tag(forecastLabel(tx.forecast!), icon: Icons.insights_outlined, color: scheme.tertiary),
      if (tx.isFixed) const _Tag('Fixo', icon: Icons.repeat),
      if (tx.isCounterpart)
        const _Tag('Contrapartida', icon: Icons.compare_arrows)
      else if (tx.hasCounterpart)
        const _Tag('Com contrapartida', icon: Icons.compare_arrows),
      if (tx.overdue) _Tag('Atrasado', icon: Icons.warning_amber_rounded, color: colors.warning),
      for (final t in tx.tags) TagChip(t),
    ];
    final forecast = tx.forecast;
    // Previsão mostra o que falta abater; fica esmaecida (é estimativa).
    final shownAmount = forecast == null ? tx.amount : forecast.remaining;
    final dim = forecast != null || !tx.affectsBalance;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            IconBadge(icon: icon, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: tx.description),
                        if (tx.installmentNumber != null)
                          TextSpan(
                            text: '  ${tx.installmentNumber}/${tx.installmentTotal}',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Wrap(spacing: 10, runSpacing: 2, children: tags),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              money(shownAmount),
              style: SewFonts.mono(theme.textTheme.bodyMedium).copyWith(
                color: dim ? amountColor.withValues(alpha: 0.7) : amountColor,
                fontWeight: FontWeight.w600,
                fontStyle: forecast != null ? FontStyle.italic : null,
              ),
            ),
            SizedBox(
              width: 44,
              child: forecast != null
                  ? busy
                        ? const Center(
                            child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : PopupMenuButton<String>(
                            tooltip: 'Ações da previsão',
                            icon: Icon(Icons.more_vert, color: scheme.outline),
                            onSelected: onForecastAction,
                            itemBuilder: (_) => [
                              if (forecast.isOpen) ...[
                                const PopupMenuItem(value: 'realize', child: Text('Lançar valor real')),
                                const PopupMenuItem(value: 'close', child: Text('Encerrar previsão')),
                              ] else
                                const PopupMenuItem(value: 'reopen', child: Text('Reabrir previsão')),
                            ],
                          )
                  : !tx.affectsBalance
                  ? Tooltip(
                      message: 'Entra no saldo pela fatura',
                      child: Icon(Icons.credit_card, size: 18, color: scheme.outline),
                    )
                  : busy
                  ? const Center(
                      child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(
                      tooltip: tx.paid ? 'Pago — marcar como pendente' : 'Pendente — marcar como pago',
                      onPressed: onTogglePaid,
                      icon: Icon(
                        tx.paid ? Icons.check_circle : Icons.radio_button_unchecked,
                        color: tx.paid ? colors.income : (tx.overdue ? colors.warning : scheme.outline),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceTile extends StatelessWidget {
  const _InvoiceTile({required this.invoice, required this.busy, required this.onPay, this.onTap});

  final InvoiceItem invoice;
  final bool busy;
  final VoidCallback onPay;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FinanceColors.of(context);
    final scheme = theme.colorScheme;
    final (statusText, statusColor) = switch (invoice.status) {
      InvoiceStatus.open => ('Aberta · fecha ${shortDate(invoice.closingDate)}', scheme.onSurfaceVariant),
      InvoiceStatus.closed => ('Fechada', scheme.onSurfaceVariant),
      InvoiceStatus.paid => (
        invoice.lastPaidAt == null ? 'Paga' : 'Paga em ${shortDate(invoice.lastPaidAt!)}',
        colors.income,
      ),
      InvoiceStatus.overdue => ('Atrasada', colors.warning),
    };
    final shown = invoice.remaining > 0 ? invoice.remaining : invoice.total;
    final cardColor = hexColor(context.read<Catalog>().card(invoice.card?.id)?.color) ?? scheme.tertiary;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            IconBadge(icon: Icons.credit_card, color: cardColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    invoice.description,
                    style: theme.textTheme.bodyLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 10,
                    runSpacing: 2,
                    children: [
                      if (invoice.account != null) _Tag(invoice.account!.name, icon: Icons.account_balance_outlined),
                      _Tag(statusText, color: statusColor),
                      if (invoice.paidAmount > 0 && invoice.remaining > 0)
                        _Tag('pago ${money(invoice.paidAmount)} de ${money(invoice.total)}'),
                      if (invoice.forecastTotal > 0)
                        _Tag(
                          '+ ${money(invoice.forecastTotal)} previsto',
                          icon: Icons.insights_outlined,
                          color: scheme.tertiary,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              money(shown),
              style: SewFonts.mono(
                theme.textTheme.bodyMedium,
              ).copyWith(color: colors.expense, fontWeight: FontWeight.w600),
            ),
            SizedBox(
              width: 44,
              child: busy
                  ? const Center(
                      child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : invoice.status == InvoiceStatus.paid
                  ? Icon(Icons.check_circle, color: colors.income)
                  : IconButton(
                      tooltip: 'Pagar fatura',
                      onPressed: onPay,
                      icon: Icon(
                        Icons.radio_button_unchecked,
                        color: invoice.status == InvoiceStatus.overdue ? colors.warning : scheme.outline,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterResult {
  const _FilterResult({
    required this.accounts,
    required this.includeCards,
    required this.cardDateView,
    required this.includeForecasts,
    required this.tags,
    this.saveAsFavorite = false,
  });

  final Set<String> accounts;
  final bool includeCards;
  final CardDateView cardDateView;
  final bool includeForecasts;
  final Set<String> tags;

  /// Aplicar e já salvar como favorito (a tela pergunta o nome).
  final bool saveAsFavorite;
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.accounts,
    required this.tags,
    required this.favorites,
    required this.selectedTags,
    required this.selected,
    required this.includeCards,
    required this.cardDateView,
    required this.includeForecasts,
    required this.forecastDefault,
  });

  final List<Account> accounts;
  final List<TagRef> tags;
  final List<FilterFavorite> favorites;
  final Set<String> selectedTags;
  final Set<String> selected;
  final bool includeCards;
  final CardDateView cardDateView;
  final bool includeForecasts;
  final bool forecastDefault;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late Set<String> _selected = {...widget.selected};
  late Set<String> _tags = {...widget.selectedTags};
  late bool _includeCards = widget.includeCards;
  late CardDateView _cardDate = widget.cardDateView;
  late bool _includeForecasts = widget.includeForecasts;

  _FilterResult _result({bool save = false}) => _FilterResult(
    accounts: _selected,
    includeCards: _includeCards,
    cardDateView: _cardDate,
    includeForecasts: _includeForecasts,
    tags: _tags,
    saveAsFavorite: save,
  );

  bool _isActive(FilterFavorite f) => f.matches(
    accountIds: _selected,
    tagIds: _tags,
    includeCards: _includeCards,
    cardDateView: _cardDate,
    includeForecasts: _includeForecasts,
  );

  void _load(FilterFavorite f) => setState(() {
    final ids = widget.accounts.map((a) => a.id).toSet();
    _selected = f.accountIds.intersection(ids);
    _tags = {...f.tagIds};
    _includeCards = f.includeCards;
    _cardDate = f.cardDateView;
    _includeForecasts = f.includeForecasts;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = widget.favorites.where(_isActive).firstOrNull;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.favorites.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
                child: Text('Favoritos', style: theme.textTheme.titleMedium),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final f in widget.favorites)
                      ChoiceChip(
                        avatar: Icon(f.isDefault ? Icons.push_pin : Icons.star_outline, size: 18),
                        label: Text(f.name),
                        selected: f == active,
                        showCheckmark: false,
                        onSelected: (_) => _load(f),
                      ),
                  ],
                ),
              ),
              const Divider(),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text('Contas', style: theme.textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Os saldos consideram só as contas marcadas. Nenhuma marcada = todas.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            for (final a in widget.accounts)
              CheckboxListTile(
                value: _selected.contains(a.id),
                onChanged: (v) => setState(() => v == true ? _selected.add(a.id) : _selected.remove(a.id)),
                title: Text(a.name),
                subtitle: Text('Saldo atual ${money(a.balance)}'),
                secondary: CircleAvatar(radius: 6, backgroundColor: hexColor(a.color) ?? theme.colorScheme.primary),
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Compras no cartão pela', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 6),
                  SegmentedButton<CardDateView>(
                    segments: const [
                      ButtonSegment(value: CardDateView.invoice, label: Text('Data do pagamento')),
                      ButtonSegment(value: CardDateView.purchase, label: Text('Data da compra')),
                    ],
                    selected: {_cardDate},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _cardDate = s.first),
                  ),
                  const SizedBox(height: 4),
                  Text(switch (_cardDate) {
                    CardDateView.invoice =>
                      'Agrupadas na fatura: um lançamento por cartão no vencimento. Toque nele para ver as compras.',
                    CardDateView.purchase => 'Cada compra no dia em que foi feita.',
                  }, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            if (_cardDate != CardDateView.invoice)
              SwitchListTile(
                value: _includeCards,
                onChanged: (v) => setState(() => _includeCards = v),
                title: const Text('Mostrar compras no cartão'),
                subtitle: const Text('Elas não mexem no saldo; a fatura sim'),
              ),
            CheckboxListTile(
              key: const ValueKey('includeForecasts'),
              value: _includeForecasts,
              onChanged: (v) => setState(() => _includeForecasts = v ?? true),
              title: const Text('Considerar previsões'),
              subtitle: const Text('Mostra as previsões abertas e soma o que falta abater no previsto'),
            ),
            if (widget.tags.isNotEmpty) ...[
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Tags', style: theme.textTheme.titleMedium),
                    Text(
                      'Só os lançamentos com alguma das tags marcadas (as compras no cartão aparecem uma a uma).',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final t in widget.tags)
                          FilterChip(
                            label: Text(t.name),
                            selected: _tags.contains(t.id),
                            onSelected: (v) => setState(() => v ? _tags.add(t.id) : _tags.remove(t.id)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _selected = {};
                      _tags = {};
                      _includeCards = true;
                      _includeForecasts = widget.forecastDefault;
                    }),
                    child: const Text('Limpar'),
                  ),
                  const Spacer(),
                  if (active == null)
                    IconButton(
                      tooltip: 'Aplicar e salvar como favorito',
                      onPressed: () => Navigator.pop(context, _result(save: true)),
                      icon: const Icon(Icons.star_border),
                    ),
                  const SizedBox(width: 4),
                  FilledButton(onPressed: () => Navigator.pop(context, _result()), child: const Text('Aplicar')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
