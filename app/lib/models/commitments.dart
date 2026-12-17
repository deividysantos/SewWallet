// Compromissos já assumidos: parcelas que faltam e despesas fixas. Valores em centavos.

int _int(Object? v) => v is num ? v.round() : 0;

class CommitmentMonth {
  const CommitmentMonth({required this.month, required this.installments, required this.fixed, required this.total});

  factory CommitmentMonth.fromJson(Map<String, dynamic> j) => CommitmentMonth(
    month: DateTime.parse(j['month'] as String),
    installments: _int(j['installments']),
    fixed: _int(j['fixed']),
    total: _int(j['total']),
  );

  final DateTime month;
  final int installments;
  final int fixed;
  final int total;
}

class InstallmentPlan {
  const InstallmentPlan({
    required this.description,
    required this.cardName,
    required this.amount,
    required this.nextNumber,
    required this.total,
    required this.remainingCount,
    required this.remainingAmount,
    required this.nextDate,
    required this.lastDate,
  });

  factory InstallmentPlan.fromJson(Map<String, dynamic> j) => InstallmentPlan(
    description: j['description'] as String,
    cardName: j['cardName'] as String?,
    amount: _int(j['amount']),
    nextNumber: j['nextNumber'] as int?,
    total: j['total'] as int?,
    remainingCount: _int(j['remainingCount']),
    remainingAmount: _int(j['remainingAmount']),
    nextDate: DateTime.parse(j['nextDate'] as String),
    lastDate: DateTime.parse(j['lastDate'] as String),
  );

  final String description;
  final String? cardName;

  /// Valor da próxima parcela.
  final int amount;
  final int? nextNumber;
  final int? total;
  final int remainingCount;
  final int remainingAmount;
  final DateTime nextDate;
  final DateTime lastDate;
}

class FixedCommitment {
  const FixedCommitment({required this.description, required this.cardName, required this.amount, required this.nextDate});

  factory FixedCommitment.fromJson(Map<String, dynamic> j) => FixedCommitment(
    description: j['description'] as String,
    cardName: j['cardName'] as String?,
    amount: _int(j['amount']),
    nextDate: DateTime.parse(j['nextDate'] as String),
  );

  final String description;
  final String? cardName;
  final int amount;
  final DateTime nextDate;
}

class CommitmentsReport {
  const CommitmentsReport({
    required this.months,
    required this.installments,
    required this.fixed,
    required this.installmentsRemaining,
    required this.fixedPerMonth,
  });

  factory CommitmentsReport.fromJson(Map<String, dynamic> j) {
    final totals = j['totals'] as Map<String, dynamic>;
    return CommitmentsReport(
      months: [for (final m in j['months'] as List) CommitmentMonth.fromJson(m as Map<String, dynamic>)],
      installments: [for (final g in j['installments'] as List) InstallmentPlan.fromJson(g as Map<String, dynamic>)],
      fixed: [for (final f in j['fixed'] as List) FixedCommitment.fromJson(f as Map<String, dynamic>)],
      installmentsRemaining: _int(totals['installmentsRemaining']),
      fixedPerMonth: _int(totals['fixedPerMonth']),
    );
  }

  final List<CommitmentMonth> months;
  final List<InstallmentPlan> installments;
  final List<FixedCommitment> fixed;

  /// Tudo o que falta pagar das parcelas, até a última.
  final int installmentsRemaining;

  /// Soma do valor mensal dos fixos.
  final int fixedPerMonth;
}
