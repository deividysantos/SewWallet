// Investimentos lidos pela Pluggy (Open Finance). Valores em centavos.

int? _int(Object? v) => v is num ? v.round() : null;
double? _dbl(Object? v) => v is num ? v.toDouble() : null;
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

class InvestmentGroupTotal {
  const InvestmentGroupTotal({
    required this.group,
    required this.label,
    required this.current,
    required this.invested,
    required this.currentWithInvested,
    required this.count,
  });

  factory InvestmentGroupTotal.fromJson(Map<String, dynamic> j) => InvestmentGroupTotal(
    group: j['group'] as String,
    label: j['label'] as String,
    current: _int(j['current']) ?? 0,
    invested: _int(j['invested']) ?? 0,
    currentWithInvested: _int(j['currentWithInvested']) ?? 0,
    count: _int(j['count']) ?? 0,
  );

  final String group;
  final String label;
  final int current;

  /// Soma do valor aplicado (só de quem a instituição informa).
  final int invested;

  /// Valor atual só dos ativos que informam o aplicado (comparável com [invested]).
  final int currentWithInvested;
  final int count;
}

class Investment {
  const Investment({
    required this.id,
    required this.name,
    required this.code,
    required this.type,
    required this.subtype,
    required this.group,
    required this.issuer,
    required this.institution,
    required this.quantity,
    required this.unitValue,
    required this.current,
    required this.amount,
    required this.balance,
    required this.invested,
    required this.withdrawable,
    required this.refDate,
    required this.dueDate,
    required this.rateLabel,
  });

  factory Investment.fromJson(Map<String, dynamic> j) => Investment(
    id: j['id'] as String,
    name: j['name'] as String,
    code: j['code'] as String?,
    type: j['type'] as String? ?? '',
    subtype: j['subtype'] as String?,
    group: j['group'] as String? ?? 'OTHER',
    issuer: j['issuer'] as String?,
    institution: j['institution'] as String? ?? '',
    quantity: _dbl(j['quantity']),
    unitValue: _dbl(j['unitValue']),
    current: _int(j['current']) ?? 0,
    amount: _int(j['amount']),
    balance: _int(j['balance']),
    invested: _int(j['invested']),
    withdrawable: _int(j['withdrawable']),
    refDate: _date(j['refDate']),
    dueDate: _date(j['dueDate']),
    rateLabel: j['rateLabel'] as String?,
  );

  final String id;
  final String name;

  /// Ticker (ações) ou CNPJ (fundos).
  final String? code;
  final String type;
  final String? subtype;
  final String group;
  final String? issuer;
  final String institution;
  final double? quantity;

  /// Preço unitário em centavos (com casas decimais).
  final double? unitValue;

  /// Valor atual (bruto, ou o saldo quando o bruto não vem).
  final int current;
  final int? amount;
  final int? balance;

  /// Valor aplicado, quando a instituição informa.
  final int? invested;
  final int? withdrawable;
  final DateTime? refDate;
  final DateTime? dueDate;

  /// Remuneração contratada ("110% do CDI").
  final String? rateLabel;

  /// Ações, FIIs e ETFs: mostra quantidade × preço.
  bool get hasQuote => quantity != null && unitValue != null && (group == 'STOCK' || group == 'FII' || group == 'ETF');

  /// Quanto rendeu sobre o aplicado (null se a instituição não informa o aplicado).
  int? get gain => invested == null ? null : current - invested!;

  /// Rendimento sobre o aplicado (0,05 = 5%); null sem aplicado.
  double? get gainRatio => invested == null || invested! <= 0 ? null : (current - invested!) / invested!;

  /// Dias até o vencimento (negativo = já venceu); null sem vencimento.
  int? daysToDue(DateTime today) {
    final d = dueDate;
    if (d == null) return null;
    return DateTime(d.year, d.month, d.day).difference(DateTime(today.year, today.month, today.day)).inDays;
  }
}

class Portfolio {
  const Portfolio({
    required this.configured,
    required this.connections,
    required this.current,
    required this.invested,
    required this.currentWithInvested,
    required this.groups,
    required this.items,
    required this.updatedAt,
    required this.syncError,
  });

  factory Portfolio.fromJson(Map<String, dynamic> j) {
    final summary = j['summary'] as Map<String, dynamic>;
    return Portfolio(
      configured: j['configured'] as bool? ?? false,
      connections: _int(j['connections']) ?? 0,
      current: _int(summary['current']) ?? 0,
      invested: _int(summary['invested']) ?? 0,
      currentWithInvested: _int(summary['currentWithInvested']) ?? 0,
      groups: [for (final g in summary['groups'] as List) InvestmentGroupTotal.fromJson(g as Map<String, dynamic>)],
      items: [for (final i in j['items'] as List) Investment.fromJson(i as Map<String, dynamic>)],
      updatedAt: _date(j['updatedAt'])?.toLocal(),
      syncError: j['syncError'] as String?,
    );
  }

  /// Open Finance ligado no servidor.
  final bool configured;

  /// Conexões cadastradas (Configurações → Open Finance).
  final int connections;
  final int current;
  final int invested;
  final int currentWithInvested;
  final List<InvestmentGroupTotal> groups;
  final List<Investment> items;
  final DateTime? updatedAt;
  final String? syncError;

  /// Rendimento sobre o aplicado dos ativos que informam o aplicado.
  int get gain => currentWithInvested - invested;
  double? get gainRatio => invested > 0 ? gain / invested : null;

  /// Todos os ativos informam o aplicado (a comparação vale para a carteira toda).
  bool get investedComplete => items.every((i) => i.invested != null);
}

class InvestmentMovement {
  const InvestmentMovement({
    required this.date,
    required this.type,
    required this.movementType,
    required this.description,
    required this.quantity,
    required this.unitValue,
    required this.amount,
  });

  factory InvestmentMovement.fromJson(Map<String, dynamic> j) => InvestmentMovement(
    date: _date(j['date']),
    type: j['type'] as String?,
    movementType: j['movementType'] as String?,
    description: j['description'] as String?,
    quantity: _dbl(j['quantity']),
    unitValue: _dbl(j['unitValue']),
    amount: _int(j['amount']),
  );

  final DateTime? date;
  final String? type;
  final String? movementType;
  final String? description;
  final double? quantity;
  final double? unitValue;
  final int? amount;
}

class InvestmentDetail {
  const InvestmentDetail({required this.investment, required this.movements, required this.movementsError});

  factory InvestmentDetail.fromJson(Map<String, dynamic> j) => InvestmentDetail(
    investment: Investment.fromJson(j),
    movements: [for (final t in j['transactions'] as List? ?? []) InvestmentMovement.fromJson(t as Map<String, dynamic>)],
    movementsError: j['transactionsError'] as String?,
  );

  final Investment investment;
  final List<InvestmentMovement> movements;
  final String? movementsError;
}
