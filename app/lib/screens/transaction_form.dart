import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ledger.dart';
import '../state/catalog.dart';
import '../state/offline.dart';
import '../state/session.dart';
import '../theme.dart';
import '../util/format.dart';
import '../util/invoice.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/common.dart';
import '../widgets/merchant_alias.dart';
import '../widgets/money_field.dart';
import '../widgets/tag_picker.dart';

enum _Repeat { none, installments, fixed }

/// Cadastro e edição de lançamento (simples, parcelado ou fixo) ou de previsão.
class TransactionForm extends StatefulWidget {
  const TransactionForm({
    super.key,
    this.existing,
    this.abate,
    this.forecast = false,
    this.type,
    this.card = false,
    this.suggestion,
  });

  final TxItem? existing;

  /// Criar o lançamento a partir de uma notificação de banco: vem preenchido e, ao salvar,
  /// a sugestão é marcada como aceita.
  final SuggestionItem? suggestion;

  /// Lançar o valor real de uma previsão: o formulário vem preenchido e vinculado a ela.
  final TxItem? abate;

  /// Novo lançamento já marcado como previsão.
  final bool forecast;

  /// Tipo escolhido no botão "+" (sem ele, o formulário mostra a escolha Despesa/Receita).
  final TxType? type;

  /// Compra no cartão (botão "Cartão" do "+").
  final bool card;

  /// Abre o formulário; retorna true se salvou ou excluiu algo.
  static Future<bool?> open(
    BuildContext context, {
    TxItem? existing,
    TxItem? abate,
    bool forecast = false,
    TxType? type,
    bool card = false,
    SuggestionItem? suggestion,
  }) => Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => TransactionForm(
        existing: existing,
        abate: abate,
        forecast: forecast,
        type: suggestion?.type ?? type,
        card: suggestion?.cardId != null || card,
        suggestion: suggestion,
      ),
    ),
  );

  @override
  State<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<TransactionForm> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _notes = TextEditingController();
  final _installments = TextEditingController(text: '2');

  late TxType _type;
  late DateTime _date;
  bool _onCard = false;
  String? _accountId;
  String? _toAccountId;
  String? _cardId;
  String? _categoryId;
  Set<String> _tagIds = {};
  bool _paid = true;
  bool _paidTouched = false;

  _Repeat _repeat = _Repeat.none;
  bool _installmentIsTotal = true;
  String _frequency = 'MONTHLY';
  DateTime? _endDate;

  bool _saving = false;

  /// Nome com que o formulário abriu: se o usuário trocar, pergunta se deve lembrar (vínculo).
  String _initialDescription = '';

  /// É uma previsão (valor estimado).
  bool _isForecast = false;

  /// Lançamento real: previsão que ele abate.
  TxItem? _forecast;
  String? _forecastId;

  /// Encerrar a previsão depois de salvar o valor real.
  bool _closeForecast = false;

  /// Gerar (ou manter) a contrapartida ligada: tipo oposto, mesmo valor, zera o lançamento.
  bool _counterpart = false;

  /// Contrapartida só em despesa/receita real, que não seja ela mesma uma contrapartida nem pagamento de fatura.
  bool get _canCounterpart =>
      !_isForecast &&
      _type != TxType.transfer &&
      !(_existing?.isCounterpart ?? false) &&
      _existing?.paysInvoiceId == null;

  TxItem? get _existing => widget.existing;
  bool get _isEdit => _existing != null;
  bool get _chooseType => !_isEdit && widget.type == null && widget.abate == null && !widget.card;
  bool get _isGrouped => _existing?.recurrenceId != null || _existing?.installmentNumber != null;
  bool get _canAbate => !_isForecast && _type != TxType.transfer && _repeat == _Repeat.none;

  /// Lançamento novo (despesa/receita): dá para trocar entre conta e cartão. Útil quando a IA
  /// confundiu débito em conta com compra no cartão numa sugestão.
  bool _canSwitchCard(Catalog catalog) =>
      !_isEdit && widget.abate == null && _type != TxType.transfer && catalog.activeCards.isNotEmpty;

  void _setOnCard(bool v) {
    final catalog = context.read<Catalog>();
    setState(() {
      _onCard = v;
      if (v && catalog.card(_cardId) == null) _cardId = catalog.activeCards.firstOrNull?.id;
      if (!v && catalog.account(_accountId) == null) _accountId = catalog.activeAccounts.firstOrNull?.id;
      // Parcelas que vieram da notificação: ao ir para o cartão, já entram parceladas.
      final s = widget.suggestion;
      if (v && _repeat == _Repeat.none && !_isForecast && s?.installments != null && s!.installments! >= 2) {
        _repeat = _Repeat.installments;
        _installments.text = '${s.installments}';
      }
    });
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    final catalog = context.read<Catalog>();
    final e = _existing;
    if (e != null) {
      _type = e.type;
      _amount.text = centsToText(e.amount);
      _description.text = e.description;
      _notes.text = e.notes ?? '';
      _date = e.date;
      _onCard = e.card != null;
      _accountId = e.account?.id;
      _toAccountId = e.toAccount?.id;
      _cardId = e.card?.id;
      _categoryId = e.category?.id;
      _tagIds = {for (final t in e.tags) t.id};
      _paid = e.paid;
      _paidTouched = true;
      _isForecast = e.isForecast;
      _forecastId = e.forecastId;
      _counterpart = e.hasCounterpart;
      if (e.isForecast) _amount.text = centsToText(e.forecast!.planned);
    } else if (widget.abate != null) {
      // Valor real de uma previsão: mesmos dados, valor = o que falta abater, data = hoje.
      final f = widget.abate!;
      _type = f.type;
      _amount.text = centsToText(f.forecast?.remaining ?? f.amount);
      _description.text = f.description;
      _date = _today;
      _onCard = f.card != null;
      _accountId = f.account?.id ?? catalog.activeAccounts.firstOrNull?.id;
      _cardId = f.card?.id ?? catalog.activeCards.firstOrNull?.id;
      _categoryId = f.category?.id;
      _forecast = f;
      _forecastId = f.id;
    } else {
      _type = widget.type ?? TxType.expense;
      _onCard = widget.card && catalog.activeCards.isNotEmpty;
      _date = _today;
      _isForecast = widget.forecast;
      final accounts = catalog.activeAccounts;
      _accountId = accounts.firstOrNull?.id;
      _toAccountId = accounts.length > 1 ? accounts[1].id : null;
      _cardId = catalog.activeCards.firstOrNull?.id;
      final s = widget.suggestion;
      if (s != null) {
        // O que a IA entendeu da notificação; o usuário confere e salva.
        if (s.amount != null) _amount.text = centsToText(s.amount!);
        _description.text = s.description ?? s.merchant ?? '';
        if (s.date != null) _date = s.date!;
        _paid = !_date.isAfter(_today);
        if (s.cardId != null && catalog.card(s.cardId) != null) _cardId = s.cardId;
        if (s.accountId != null && catalog.account(s.accountId) != null) _accountId = s.accountId;
        if (_accountId == _toAccountId) _toAccountId = accounts.where((a) => a.id != _accountId).firstOrNull?.id;
        if (s.categoryId != null && catalog.categories.any((c) => c.id == s.categoryId)) _categoryId = s.categoryId;
        if (s.installments != null && s.installments! >= 2 && _onCard) {
          _repeat = _Repeat.installments;
          _installments.text = '${s.installments}';
        }
      }
    }
    _initialDescription = _description.text.trim();
    if (_forecastId != null && _forecast == null) _loadLinkedForecast();
  }

  /// Edição de um lançamento que abate uma previsão: busca os dados dela para mostrar.
  Future<void> _loadLinkedForecast() async {
    try {
      final j = await context.read<Session>().api.get('/transactions/$_forecastId');
      if (mounted) setState(() => _forecast = TxItem.fromJson(j as Map<String, dynamic>));
    } catch (_) {}
  }

  Future<void> _pickForecast() async {
    final api = context.read<Session>().api;
    List<TxItem> open;
    try {
      final j =
          await api.get('/transactions/forecasts/open', query: {'type': _type == TxType.income ? 'INCOME' : 'EXPENSE'})
              as List;
      open = [for (final x in j) TxItem.fromJson(x as Map<String, dynamic>)];
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
      return;
    }
    // As da mesma categoria primeiro, depois por data.
    open.sort((a, b) {
      final ca = a.category?.id == _categoryId ? 0 : 1;
      final cb = b.category?.id == _categoryId ? 0 : 1;
      return ca != cb ? ca - cb : a.date.compareTo(b.date);
    });
    if (!mounted) return;
    final picked = await showModalBottomSheet<TxItem>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: open.isEmpty
            ? const Padding(padding: EdgeInsets.all(24), child: Text('Nenhuma previsão aberta deste tipo.'))
            : ListView(
                shrinkWrap: true,
                children: [
                  const ListTile(title: Text('Abater de qual previsão?')),
                  for (final f in open)
                    ListTile(
                      leading: const Icon(Icons.insights_outlined),
                      title: Text(f.description),
                      subtitle: Text(
                        'até ${shortDate(f.date)} · ${f.category?.name ?? 'Sem categoria'} · '
                        '${f.card?.name ?? f.account?.name ?? ''}',
                      ),
                      trailing: Text('resta ${money(f.forecast!.remaining)}'),
                      onTap: () => Navigator.pop(ctx, f),
                    ),
                ],
              ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _forecast = picked;
      _forecastId = picked.id;
      if (_categoryId == null && picked.category != null) _categoryId = picked.category!.id;
      if (_description.text.trim().isEmpty) _description.text = picked.description;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _notes.dispose();
    _installments.dispose();
    super.dispose();
  }

  void _setType(TxType t) {
    final catalog = context.read<Catalog>();
    setState(() {
      _type = t;
      if (t == TxType.transfer) {
        _onCard = false;
        _isForecast = false;
      }
      if (_forecast != null && _forecast!.type != t) {
        _forecast = null;
        _forecastId = null;
      }
      final cat = catalog.categories.where((c) => c.id == _categoryId).firstOrNull;
      if (cat != null && cat.isIncome != (t == TxType.income)) _categoryId = null;
    });
  }

  void _setDate(DateTime d) {
    setState(() {
      _date = d;
      // Até o usuário mexer no "Pago", acompanha a data: passado = pago, futuro = pendente.
      if (!_paidTouched) _paid = !d.isAfter(_today);
    });
  }

  Future<void> _pickDate({bool end = false}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: end ? (_endDate ?? _date) : _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    if (end) {
      setState(() => _endDate = picked);
    } else {
      _setDate(picked);
    }
  }

  Future<String?> _askScope({required bool deleting}) => showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(deleting ? 'Excluir quais?' : 'Aplicar a mudança em'),
      children: [
        if (!deleting)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Data, conta/cartão e status só mudam em "Só este". Descrição, valor, categoria, '
              'tags e observação valem para os escolhidos.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'one'), child: const Text('Só este')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'future'), child: const Text('Este e os próximos')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'all'), child: const Text('Todos')),
      ],
    ),
  );

  Map<String, dynamic> _fullBody(int cents) => {
    'description': _description.text.trim(),
    'amount': cents,
    'date': apiDate(_date),
    'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    'tagIds': _tagIds.toList(),
    if (_type != TxType.transfer) 'categoryId': _categoryId,
    if (_type == TxType.transfer) ...{
      'accountId': _accountId,
      'toAccountId': _toAccountId,
      'status': _paid ? 'PAID' : 'PENDING',
    } else if (_onCard)
      'cardId': _cardId
    else ...{
      'accountId': _accountId,
      if (!_isForecast) 'status': _paid ? 'PAID' : 'PENDING',
    },
    if (!_isForecast && _type != TxType.transfer && (_isEdit || _repeat == _Repeat.none)) 'forecastId': _forecastId,
    if (_canCounterpart && (_isEdit ? _counterpart != _existing!.hasCounterpart : _counterpart))
      'counterpart': _counterpart,
  };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final api = context.read<Session>().api;
    final offline = context.read<Session>().offline;
    final catalog = context.read<Catalog>();
    final cents = textToCents(_amount.text);

    // Pergunta o escopo antes de mostrar o "salvando".
    var scope = 'one';
    if (_isEdit && _isGrouped) {
      final s = await _askScope(deleting: false);
      if (s == null) return;
      scope = s;
    }

    String? message;
    setState(() => _saving = true);
    try {
      if (_isEdit) {
        final body = scope == 'one'
            ? _fullBody(cents)
            : {
                'description': _description.text.trim(),
                'amount': cents,
                'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
                'tagIds': _tagIds.toList(),
                if (_type != TxType.transfer) 'categoryId': _categoryId,
              };
        await api.put('/transactions/${_existing!.id}', body, query: {'scope': scope});
      } else {
        final body = {
          'type': switch (_type) {
            TxType.income => 'INCOME',
            TxType.expense => 'EXPENSE',
            TxType.transfer => 'TRANSFER',
          },
          ..._fullBody(cents),
          if (_isForecast) 'isForecast': true,
          if (_repeat == _Repeat.installments)
            'installments': {
              'total': int.parse(_installments.text),
              'amountIs': _installmentIsTotal ? 'total' : 'each',
            },
          if (_repeat == _Repeat.fixed)
            'recurrence': {'frequency': _frequency, if (_endDate != null) 'endDate': apiDate(_endDate!)},
        };
        // Sem conexão, vai para a fila do celular e sobe quando o servidor voltar.
        final s = widget.suggestion;
        final run = await offline.run(
          api,
          PendingOp(
            path: '/transactions',
            body: body,
            label: _description.text.trim(),
            amount: cents,
            date: apiDate(_date),
            income: _type == TxType.income,
            where: _type == TxType.transfer
                ? 'Transferência'
                : _onCard
                ? catalog.card(_cardId)?.name
                : catalog.account(_accountId)?.name,
            acceptSuggestionId: s?.id,
          ),
        );
        if (run.queued) {
          if (!mounted) return;
          showSnack(
            context,
            _closeForecast
                ? 'Sem conexão: guardado no celular, envia quando voltar. Encerre a previsão depois.'
                : 'Sem conexão: guardado no celular, envia sozinho quando voltar',
          );
          Navigator.pop(context, true);
          return;
        }
        final res = run.response as Map<String, dynamic>;
        final count = res['count'] as int;
        if (count > 1) message = _isForecast ? '$count previsões criadas' : '$count lançamentos criados';
        if (s != null) message ??= 'Lançamento criado a partir da notificação';
      }
      if (_closeForecast && _forecastId != null) {
        await api.patch('/transactions/$_forecastId/forecast-state', {'state': 'CLOSED'});
        message ??= 'Previsão encerrada';
      }
      await catalog.refresh();
      if (!mounted) return;
      if (message != null) showSnack(context, message);
      // Trocou o nome de algo que veio do banco (notificação/OFX): lembrar para as próximas?
      final raw = widget.suggestion?.merchant ?? _existing?.externalName;
      final name = _description.text.trim();
      if (raw != null && name != _initialDescription && aliasWorthAsking(raw, name)) {
        setState(() => _saving = false); // já salvou: sem "salvando" atrás da pergunta
        await offerMerchantAlias(context, rawName: raw, name: name);
        if (!mounted) return;
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final api = context.read<Session>().api;
    final catalog = context.read<Catalog>();
    var scope = 'one';
    if (_isGrouped) {
      final s = await _askScope(deleting: true);
      if (s == null) return;
      scope = s;
    } else {
      if (!mounted) return;
      final ok = await confirm(
        context,
        title: 'Excluir lançamento',
        message: _existing!.isCounterpart
            ? '"${_existing!.description}" e o lançamento de origem serão excluídos.'
            : _existing!.hasCounterpart
            ? '"${_existing!.description}" e a sua contrapartida serão excluídos.'
            : '"${_existing!.description}" será excluído.',
        confirmLabel: 'Excluir',
        destructive: true,
      );
      if (!ok) return;
    }
    setState(() => _saving = true);
    try {
      await api.delete('/transactions/${_existing!.id}', query: {'scope': scope});
      await catalog.refresh();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Catalog>();
    final theme = Theme.of(context);
    final accounts = catalog.activeAccounts;
    final card = catalog.card(_cardId);

    if (accounts.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Novo lançamento')),
        body: const EmptyView(
          icon: Icons.account_balance_outlined,
          message: 'Cadastre uma conta na aba Contas antes de lançar.',
        ),
      );
    }

    final colors = FinanceColors.of(context);
    final scheme = theme.colorScheme;
    final typeColor = switch (_type) {
      TxType.expense => colors.expense,
      TxType.income => colors.income,
      TxType.transfer => scheme.tertiary,
    };

    // Mantém visível uma conta arquivada já usada no lançamento.
    final accountOptions = [
      for (final a in accounts) _Option(a.id, a.name, hexColor(a.color), Icons.account_balance_outlined),
      if (_accountId != null && accounts.every((a) => a.id != _accountId))
        _Option(
          _accountId!,
          catalog.account(_accountId)?.name ?? 'Conta',
          hexColor(catalog.account(_accountId)?.color),
          Icons.inventory_2_outlined,
        ),
    ];
    final cardOptions = [for (final c in catalog.cards) _Option(c.id, c.name, hexColor(c.color), Icons.credit_card)];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isForecast
              ? '${_isEdit ? 'Editar previsão' : 'Previsão'} a ${_type == TxType.income ? 'receber' : 'pagar'}'
              : _isEdit
              ? 'Editar lançamento'
              : _onCard
              ? 'Compra no cartão'
              : switch (_type) {
                  TxType.expense => 'Nova despesa',
                  TxType.income => 'Nova receita',
                  TxType.transfer => 'Nova transferência',
                },
        ),
        actions: [
          if (_isEdit)
            IconButton(tooltip: 'Excluir', onPressed: _saving ? null : _delete, icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: Form(
        key: _form,
        child: Column(
          children: [
            Expanded(
              // Column (não ListView): todos os campos ficam montados, então a validação vale até
              // para os que rolaram para fora da tela.
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _amountHero(theme, typeColor),
                    _Section(
                      title: 'Detalhes',
                      icon: Icons.edit_note,
                      children: [
                        TextFormField(
                          controller: _description,
                          decoration: const InputDecoration(labelText: 'Descrição', prefixIcon: Icon(Icons.short_text)),
                          textCapitalization: TextCapitalization.sentences,
                          validator: (v) => (v ?? '').trim().isEmpty ? 'Informe uma descrição' : null,
                        ),
                        if (_type != TxType.transfer) ...[
                          const SizedBox(height: 12),
                          CategoryDropdown(
                            income: _type == TxType.income,
                            value: _categoryId,
                            onChanged: (v) => setState(() => _categoryId = v),
                          ),
                        ],
                      ],
                    ),
                    _Section(
                      title: _type == TxType.transfer
                          ? 'Entre contas'
                          : _onCard
                          ? 'Cartão'
                          : 'Conta',
                      icon: _onCard ? Icons.credit_card : Icons.account_balance_outlined,
                      children: [
                        if (_canSwitchCard(catalog)) ...[
                          SegmentedButton<bool>(
                            key: const ValueKey('onCardSwitch'),
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text('Conta'),
                                icon: Icon(Icons.account_balance_outlined),
                              ),
                              ButtonSegment(value: true, label: Text('Cartão'), icon: Icon(Icons.credit_card)),
                            ],
                            selected: {_onCard},
                            onSelectionChanged: (s) => _setOnCard(s.first),
                            showSelectedIcon: false,
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_type == TxType.transfer) ...[
                          _OptionPicker(
                            key: const ValueKey('from'),
                            label: 'De (conta de origem)',
                            options: accountOptions,
                            value: _accountId,
                            onChanged: (v) => setState(() => _accountId = v),
                            validator: (v) => v == null ? 'Escolha a conta' : null,
                          ),
                          const SizedBox(height: 12),
                          _OptionPicker(
                            key: const ValueKey('to'),
                            label: 'Para (conta de destino)',
                            options: [
                              for (final o in accountOptions)
                                if (o.id != _accountId) o,
                            ],
                            value: _toAccountId == _accountId ? null : _toAccountId,
                            onChanged: (v) => setState(() => _toAccountId = v),
                            validator: (v) => v == null || v == _accountId ? 'Escolha a conta de destino' : null,
                          ),
                        ] else if (_onCard)
                          _OptionPicker(
                            key: const ValueKey('card'),
                            options: cardOptions,
                            value: _cardId,
                            onChanged: (v) => setState(() => _cardId = v),
                            validator: (v) => v == null ? 'Escolha o cartão' : null,
                            helper: card == null
                                ? null
                                : 'Entra na fatura que vence em ${shortDate(invoiceDueFor(_date, card))}',
                          )
                        else
                          _OptionPicker(
                            key: const ValueKey('account'),
                            options: accountOptions,
                            value: _accountId,
                            onChanged: (v) => setState(() => _accountId = v),
                            validator: (v) => v == null ? 'Escolha a conta' : null,
                          ),
                      ],
                    ),
                    _Section(
                      title: 'Situação',
                      icon: Icons.task_alt,
                      children: [
                        if (!_onCard && !_isForecast)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            secondary: Icon(
                              _paid ? Icons.check_circle : Icons.radio_button_unchecked,
                              color: _paid ? colors.income : scheme.outline,
                            ),
                            value: _paid,
                            onChanged: (v) => setState(() {
                              _paid = v;
                              _paidTouched = true;
                            }),
                            title: Text(switch (_type) {
                              TxType.income => 'Recebido',
                              TxType.expense => 'Pago',
                              TxType.transfer => 'Realizada',
                            }),
                            subtitle: Text(
                              _repeat == _Repeat.none
                                  ? 'Desligado = pendente (entra só no saldo previsto)'
                                  : 'Vale para as ocorrências até hoje; as futuras ficam pendentes',
                            ),
                          ),
                        if (_type != TxType.transfer)
                          SwitchListTile(
                            key: const ValueKey('forecastSwitch'),
                            contentPadding: EdgeInsets.zero,
                            secondary: Icon(Icons.insights_outlined, color: _isForecast ? scheme.tertiary : null),
                            value: _isForecast,
                            onChanged: _isEdit || widget.abate != null
                                ? null
                                : (v) => setState(() {
                                    _isForecast = v;
                                    if (v) {
                                      if (_repeat == _Repeat.installments) _repeat = _Repeat.none;
                                      _forecast = null;
                                      _forecastId = null;
                                    }
                                  }),
                            title: const Text('É uma previsão'),
                            subtitle: Text(
                              _isForecast
                                  ? 'Valor estimado até a data. Os lançamentos reais abatem dele; '
                                        'se a data passar, a previsão expira'
                                  : 'Desligado = lançamento real',
                            ),
                          ),
                        if (_canCounterpart) _counterpartTile(catalog),
                        if (_canAbate) _abateTile(theme),
                        if (_existing?.isCounterpart ?? false) _counterpartInfo(),
                        if (_isForecast && _isEdit && _existing!.forecast != null)
                          _forecastInfo(theme, _existing!.forecast!),
                      ],
                    ),
                    if (!_isEdit)
                      _Section(
                        title: 'Repetição',
                        icon: Icons.repeat,
                        children: [
                          SegmentedButton<_Repeat>(
                            segments: [
                              const ButtonSegment(value: _Repeat.none, label: Text('Não repete')),
                              ButtonSegment(
                                value: _Repeat.installments,
                                label: const Text('Parcelado'),
                                enabled: !_isForecast,
                              ),
                              const ButtonSegment(value: _Repeat.fixed, label: Text('Fixo')),
                            ],
                            selected: {_repeat},
                            onSelectionChanged: (s) => setState(() {
                              _repeat = s.first;
                              if (_repeat != _Repeat.none) {
                                _forecast = null;
                                _forecastId = null;
                              }
                            }),
                            showSelectedIcon: false,
                          ),
                          if (_repeat == _Repeat.installments) ..._installmentFields(theme),
                          if (_repeat == _Repeat.fixed) ..._fixedFields(theme),
                        ],
                      ),
                    if (_isEdit && _isGrouped)
                      _Section(
                        title: 'Repetição',
                        icon: _existing!.isFixed ? Icons.repeat : Icons.view_week_outlined,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              _existing!.isFixed
                                  ? 'Lançamento fixo'
                                  : 'Parcela ${_existing!.installmentNumber}/${_existing!.installmentTotal}',
                            ),
                            subtitle: const Text(
                              'Ao salvar ou excluir, você escolhe se vale só para este ou também para os outros.',
                            ),
                          ),
                        ],
                      ),
                    _Section(
                      title: 'Mais',
                      icon: Icons.sell_outlined,
                      children: [
                        TagPicker(selected: _tagIds, onChanged: (s) => setState(() => _tagIds = s)),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _notes,
                          decoration: const InputDecoration(
                            labelText: 'Observação (opcional)',
                            prefixIcon: Icon(Icons.notes),
                          ),
                          maxLines: 3,
                          minLines: 1,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // Fica sempre à vista, acima do teclado.
            Material(
              color: theme.colorScheme.surface,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Expanded(child: _saveSummary(theme, typeColor)),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        style: FilledButton.styleFrom(minimumSize: const Size(140, 48)),
                        icon: _saving
                            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.check),
                        label: const Text('Salvar'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Topo do formulário: tipo (quando dá para escolher), valor em destaque e data.
  Widget _amountHero(ThemeData theme, Color typeColor) {
    final typeIcon = switch (_type) {
      TxType.expense => Icons.arrow_downward,
      TxType.income => Icons.arrow_upward,
      TxType.transfer => Icons.swap_horiz,
    };
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: typeColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: typeColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // O tipo vem do botão "+"; a escolha só aparece quando o formulário abre sem ele
          // (ex.: "Nova previsão"), e sem transferência e cartão.
          if (_chooseType) ...[
            SegmentedButton<TxType>(
              segments: const [
                ButtonSegment(value: TxType.expense, label: Text('Despesa'), icon: Icon(Icons.arrow_downward)),
                ButtonSegment(value: TxType.income, label: Text('Receita'), icon: Icon(Icons.arrow_upward)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => _setType(s.first),
              showSelectedIcon: false,
            ),
            const SizedBox(height: 12),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: typeColor.withValues(alpha: 0.16),
                child: Icon(
                  _isForecast ? Icons.insights_outlined : (_onCard ? Icons.credit_card : typeIcon),
                  color: typeColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MoneyField(
                  controller: _amount,
                  label: _isForecast
                      ? 'Valor previsto'
                      : _repeat == _Repeat.installments && _installmentIsTotal
                      ? 'Valor total'
                      : 'Valor',
                  autofocus: !_isEdit,
                  style: SewFonts.mono(
                    theme.textTheme.headlineMedium,
                  ).copyWith(color: typeColor, fontWeight: FontWeight.w700),
                  decoration: const InputDecoration(
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                  validator: (c) => c <= 0 ? 'Informe o valor' : null,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _DateRow(date: _date, today: _today, onPick: () => _pickDate(), onSelect: _setDate),
        ],
      ),
    );
  }

  /// Resumo ao lado do "Salvar": o valor e para onde vai.
  Widget _saveSummary(ThemeData theme, Color typeColor) {
    final catalog = context.read<Catalog>();
    final cents = textToCents(_amount.text);
    final where = _type == TxType.transfer
        ? '${catalog.account(_accountId)?.name ?? '?'} → ${catalog.account(_toAccountId)?.name ?? '?'}'
        : _onCard
        ? catalog.card(_cardId)?.name ?? ''
        : catalog.account(_accountId)?.name ?? '';
    final repeat = switch (_repeat) {
      _Repeat.none => '',
      _Repeat.installments => ' · ${int.tryParse(_installments.text) ?? '?'}×',
      _Repeat.fixed => ' · fixo',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          money(cents),
          style: SewFonts.mono(theme.textTheme.titleMedium).copyWith(color: typeColor, fontWeight: FontWeight.w700),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          '$where$repeat',
          style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  /// Lançamento real: escolher a previsão que ele abate.
  Widget _abateTile(ThemeData theme) {
    final f = _forecast;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              key: const ValueKey('abateTile'),
              leading: const Icon(Icons.insights_outlined),
              title: Text(f == null ? 'Abater de uma previsão (opcional)' : 'Abate de: ${f.description}'),
              subtitle: f == null
                  ? const Text('O valor deste lançamento sai do que falta da previsão')
                  : f.forecast == null
                  ? null
                  : Text(
                      'até ${shortDate(f.date)} · previsto ${money(f.forecast!.planned)} · '
                      'resta ${money(f.forecast!.remaining)}',
                    ),
              trailing: f == null
                  ? const Icon(Icons.chevron_right)
                  : IconButton(
                      tooltip: 'Desvincular',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        _forecast = null;
                        _forecastId = null;
                        _closeForecast = false;
                      }),
                    ),
              onTap: _pickForecast,
            ),
            if (_forecastId != null && !_isEdit)
              CheckboxListTile(
                key: const ValueKey('closeForecast'),
                value: _closeForecast,
                onChanged: (v) => setState(() => _closeForecast = v ?? false),
                title: const Text('Encerrar a previsão após salvar'),
                subtitle: const Text('O que sobrar dela deixa de contar nos saldos'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _counterpartTile(Catalog catalog) {
    final card = _onCard ? catalog.card(_cardId) : null;
    final opposite = _type == TxType.expense ? 'Receita' : 'Despesa';
    final where = card != null
        ? 'na conta ${catalog.account(card.paymentAccountId)?.name ?? 'que paga a fatura'}, '
              'no vencimento da fatura (${shortDate(invoiceDueFor(_date, card))})'
        : 'na mesma conta e data';
    return SwitchListTile(
      key: const ValueKey('counterpartSwitch'),
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.compare_arrows),
      value: _counterpart,
      onChanged: (v) => setState(() => _counterpart = v),
      title: const Text('Gerar contrapartida'),
      subtitle: Text(
        _counterpart
            ? '$opposite de mesmo valor $where, "Compensação de: ...". '
                  'Valor e data andam juntos; excluir um exclui o outro'
            : 'Ex.: compra para alguém que vai te pagar depois',
      ),
    );
  }

  Widget _counterpartInfo() => const Padding(
    padding: EdgeInsets.only(top: 8),
    child: Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(Icons.compare_arrows),
        title: Text('Contrapartida'),
        subtitle: Text(
          'Ligada ao lançamento de origem: o valor muda lá também (a data, se a origem é '
          'em conta), e excluir esta exclui a origem.',
        ),
      ),
    ),
  );

  Widget _forecastInfo(ThemeData theme, ForecastInfo f) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.insights_outlined),
        title: Text(switch (f.state) {
          ForecastState.open => 'Previsão aberta',
          ForecastState.closed => 'Previsão encerrada',
          ForecastState.expired => 'Previsão expirada',
        }),
        subtitle: Text('Previsto ${money(f.planned)} · abatido ${money(f.abated)} · resta ${money(f.remaining)}'),
      ),
    ),
  );

  List<Widget> _installmentFields(ThemeData theme) {
    final n = int.tryParse(_installments.text) ?? 0;
    final cents = textToCents(_amount.text);
    String? preview;
    if (n >= 2 && cents > 0) {
      preview = _installmentIsTotal
          ? '$n× de ${money(cents ~/ n)} (total ${money(cents)})'
          : '$n× de ${money(cents)} (total ${money(cents * n)})';
    }
    return [
      const SizedBox(height: 16),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: TextFormField(
              controller: _installments,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Parcelas'),
              onChanged: (_) => setState(() {}),
              validator: (v) {
                final x = int.tryParse(v ?? '');
                return x == null || x < 2 || x > 360 ? '2 a 360' : null;
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Valor total')),
                ButtonSegment(value: false, label: Text('Cada parcela')),
              ],
              selected: {_installmentIsTotal},
              onSelectionChanged: (s) => setState(() => _installmentIsTotal = s.first),
              showSelectedIcon: false,
            ),
          ),
        ],
      ),
      if (preview != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(preview, style: theme.textTheme.bodySmall),
        ),
      if (_onCard)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Cada parcela vai para a fatura do mês seguinte.', style: theme.textTheme.bodySmall),
        ),
    ];
  }

  List<Widget> _fixedFields(ThemeData theme) => [
    const SizedBox(height: 16),
    DropdownButtonFormField<String>(
      initialValue: _frequency,
      items: const [
        DropdownMenuItem(value: 'MONTHLY', child: Text('Todo mês')),
        DropdownMenuItem(value: 'WEEKLY', child: Text('Toda semana')),
        DropdownMenuItem(value: 'YEARLY', child: Text('Todo ano')),
      ],
      decoration: const InputDecoration(labelText: 'Frequência'),
      onChanged: (v) => setState(() => _frequency = v ?? 'MONTHLY'),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _endDate != null,
      onChanged: (v) {
        if (v) {
          _pickDate(end: true);
        } else {
          setState(() => _endDate = null);
        }
      },
      title: const Text('Tem data final'),
      subtitle: Text(
        _endDate == null
            ? 'Sem data final: o app mantém os próximos 12 meses lançados'
            : 'Até ${shortDate(_endDate!)}/${_endDate!.year}',
      ),
    ),
    if (_endDate != null && _endDate!.isBefore(_date))
      Text('A data final é antes da data inicial', style: TextStyle(color: theme.colorScheme.error)),
  ];
}

/// Bloco do formulário: título pequeno com ícone e os campos num cartão.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, required this.children});

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final caps = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      letterSpacing: 1.1,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Row(
              children: [
                Icon(icon, size: 14, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(title.toUpperCase(), style: caps),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ],
      ),
    );
  }
}

class _Option {
  const _Option(this.id, this.name, this.color, this.icon);
  final String id;
  final String name;
  final Color? color;
  final IconData icon;
}

/// Escolha de conta ou cartão em chips (um toque), com validação de formulário.
class _OptionPicker extends StatelessWidget {
  const _OptionPicker({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.helper,
    this.validator,
  });

  final List<_Option> options;
  final String? value;
  final ValueChanged<String> onChanged;
  final String? label;
  final String? helper;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return FormField<String>(
      // O valor vem de fora: recria o campo quando ele muda, para a validação ver o atual.
      key: ValueKey(value),
      initialValue: value,
      validator: validator,
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(label!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in options)
                ChoiceChip(
                  avatar: Icon(o.icon, size: 18, color: o.color ?? scheme.primary),
                  label: Text(o.name),
                  selected: o.id == value,
                  showCheckmark: false,
                  selectedColor: (o.color ?? scheme.primary).withValues(alpha: 0.18),
                  side: BorderSide(
                    color: o.id == value ? (o.color ?? scheme.primary) : scheme.outlineVariant,
                    width: o.id == value ? 1.6 : 1,
                  ),
                  onSelected: (_) => onChanged(o.id),
                ),
            ],
          ),
          if (field.hasError)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(field.errorText!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
            )
          else if (helper != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(helper!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({required this.date, required this.today, required this.onPick, required this.onSelect});

  final DateTime date;
  final DateTime today;
  final VoidCallback onPick;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final yesterday = today.subtract(const Duration(days: 1));
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: onPick,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: Text('${shortDate(date)}/${date.year}', maxLines: 1, overflow: TextOverflow.ellipsis),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ChoiceChip(
          label: const Text('Hoje'),
          selected: sameDay(date, today),
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          onSelected: (_) => onSelect(today),
        ),
        const SizedBox(width: 6),
        ChoiceChip(
          label: const Text('Ontem'),
          selected: sameDay(date, yesterday),
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          onSelected: (_) => onSelect(yesterday),
        ),
      ],
    );
  }
}
