import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier, setEquals;
import 'package:shared_preferences/shared_preferences.dart';

/// Como as compras no cartão aparecem na lista de lançamentos.
enum CardDateView {
  /// Pela data do pagamento: um lançamento de fatura por cartão, no vencimento
  /// (as compras ficam no detalhe da fatura).
  invoice,

  /// Cada compra na data da compra.
  purchase,
}

/// Um conjunto de filtros da lista de lançamentos salvo com um nome.
class FilterFavorite {
  const FilterFavorite({
    required this.id,
    required this.name,
    this.accountIds = const {},
    this.tagIds = const {},
    this.includeCards = true,
    this.cardDateView = CardDateView.invoice,
    this.includeForecasts = true,
    this.isDefault = false,
  });

  final String id;
  final String name;
  final Set<String> accountIds;
  final Set<String> tagIds;
  final bool includeCards;
  final CardDateView cardDateView;
  final bool includeForecasts;

  /// A lista já abre com este filtro.
  final bool isDefault;

  /// Mesmos filtros (o nome e o "padrão" não contam).
  bool matches({
    required Set<String> accountIds,
    required Set<String> tagIds,
    required bool includeCards,
    required CardDateView cardDateView,
    required bool includeForecasts,
  }) =>
      setEquals(this.accountIds, accountIds) &&
      setEquals(this.tagIds, tagIds) &&
      // "Mostrar compras no cartão" só existe na visão pela data da compra.
      (cardDateView == CardDateView.invoice || this.includeCards == includeCards) &&
      this.cardDateView == cardDateView &&
      this.includeForecasts == includeForecasts;

  FilterFavorite copyWith({String? name, bool? isDefault}) => FilterFavorite(
    id: id,
    name: name ?? this.name,
    accountIds: accountIds,
    tagIds: tagIds,
    includeCards: includeCards,
    cardDateView: cardDateView,
    includeForecasts: includeForecasts,
    isDefault: isDefault ?? this.isDefault,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'accountIds': accountIds.toList(),
    'tagIds': tagIds.toList(),
    'includeCards': includeCards,
    'cardDateView': cardDateView.name,
    'includeForecasts': includeForecasts,
    'isDefault': isDefault,
  };

  factory FilterFavorite.fromJson(Map<String, dynamic> j) => FilterFavorite(
    id: j['id'] as String,
    name: j['name'] as String,
    accountIds: {...((j['accountIds'] as List?) ?? const []).cast<String>()},
    tagIds: {...((j['tagIds'] as List?) ?? const []).cast<String>()},
    includeCards: j['includeCards'] as bool? ?? true,
    cardDateView: j['cardDateView'] == 'purchase' ? CardDateView.purchase : CardDateView.invoice,
    includeForecasts: j['includeForecasts'] as bool? ?? true,
    isDefault: j['isDefault'] as bool? ?? false,
  );
}

/// Preferências do app, salvas no aparelho.
class AppSettings extends ChangeNotifier {
  static const _kCardDateView = 'settings.cardDateView';

  static const _kIncludeForecasts = 'settings.includeForecasts';

  static const _kFilterFavorites = 'settings.filterFavorites';

  CardDateView cardDateView = CardDateView.invoice;

  /// Valor inicial do "Considerar previsões" na lista e nos relatórios.
  bool includeForecasts = true;

  /// Filtros favoritos da lista de lançamentos.
  List<FilterFavorite> filterFavorites = [];

  FilterFavorite? get defaultFilter => filterFavorites.where((f) => f.isDefault).firstOrNull;

  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // "payment" (versões antigas: compras soltas no vencimento) virou a visão agrupada.
      cardDateView = prefs.getString(_kCardDateView) == 'purchase' ? CardDateView.purchase : CardDateView.invoice;
      includeForecasts = prefs.getBool(_kIncludeForecasts) ?? true;
      final raw = prefs.getString(_kFilterFavorites);
      if (raw != null) {
        filterFavorites = [
          for (final j in jsonDecode(raw) as List) FilterFavorite.fromJson(j as Map<String, dynamic>),
        ];
      }
    } catch (_) {
      // Sem armazenamento (ou salvo num formato antigo): fica no padrão.
    }
  }

  Future<void> setCardDateView(CardDateView v) async {
    if (v == cardDateView) return;
    cardDateView = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCardDateView, v.name);
    } catch (_) {}
  }

  Future<void> setIncludeForecasts(bool v) async {
    if (v == includeForecasts) return;
    includeForecasts = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kIncludeForecasts, v);
    } catch (_) {}
  }

  /// Cria ou atualiza (pelo id) um favorito. Marcar um como padrão desmarca os outros.
  Future<void> saveFilterFavorite(FilterFavorite f) async {
    final list = [
      for (final x in filterFavorites)
        if (x.id != f.id) f.isDefault ? x.copyWith(isDefault: false) : x,
    ];
    final i = filterFavorites.indexWhere((x) => x.id == f.id);
    if (i < 0) {
      list.add(f);
    } else {
      list.insert(i, f);
    }
    await _storeFavorites(list);
  }

  Future<void> removeFilterFavorite(String id) => _storeFavorites([
    for (final x in filterFavorites)
      if (x.id != id) x,
  ]);

  /// Marca (ou desmarca, com null) o favorito com que a lista abre.
  Future<void> setDefaultFilter(String? id) => _storeFavorites([
    for (final x in filterFavorites) x.copyWith(isDefault: x.id == id),
  ]);

  Future<void> _storeFavorites(List<FilterFavorite> list) async {
    filterFavorites = list;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kFilterFavorites, jsonEncode([for (final f in list) f.toJson()]));
    } catch (_) {}
  }
}
