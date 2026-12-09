import 'debt_schedule.dart';

enum DebtType {
  loan,
  bank,
  installment,
  mortgage,
  auto,
  creditCard,
  lease,
  personal,
  lent,
  custom,
}

class Debt {
  const Debt({
    required this.id,
    required this.name,
    required this.type,
    required this.counterparty,
    required this.accountId,
    required this.currency,
    required this.originalMinor,
    required this.outstandingMinor,
    this.due,
    this.duePrincipalMinor = 0,
    this.dueCostsMinor = 0,
    this.note = '',
    this.archived = false,
    this.revision = 0,
    this.schedule = const [],
  });

  factory Debt.fromJson(Map<String, dynamic> row) => Debt(
    id: row['id'] as String,
    name: row['name'] as String,
    type: DebtType.values.byName(row['type'] as String),
    counterparty: row['counterparty'] as String,
    accountId: row['account_id'] as String,
    currency: row['currency'] as String,
    originalMinor: row['original_minor'] as int,
    outstandingMinor: row['outstanding_minor'] as int,
    due: row['due'] == null ? null : DateTime.parse(row['due'] as String),
    duePrincipalMinor: row['due_principal_minor'] as int,
    dueCostsMinor: row['due_costs_minor'] as int,
    note: row['note'] as String,
    archived: row['archived'] as bool,
    revision: row['revision'] as int,
    schedule: (row['schedule'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(DebtInstallment.fromJson)
        .toList(),
  );

  final String id;
  final String name;
  final DebtType type;
  final String counterparty;
  final String accountId;
  final String currency;
  final int originalMinor;
  final int outstandingMinor;
  final DateTime? due;
  final int duePrincipalMinor;
  final int dueCostsMinor;
  final String note;
  final bool archived;
  final int revision;
  final List<DebtInstallment> schedule;

  bool get moneyLent => type == DebtType.lent;
  bool get isSettled =>
      outstandingMinor == 0 && duePrincipalMinor == 0 && dueCostsMinor == 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'counterparty': counterparty,
    'account_id': accountId,
    'currency': currency,
    'original_minor': originalMinor,
    'outstanding_minor': outstandingMinor,
    'due': due?.toIso8601String(),
    'due_principal_minor': duePrincipalMinor,
    'due_costs_minor': dueCostsMinor,
    'note': note,
    'archived': archived,
    'revision': revision,
    if (schedule.isNotEmpty)
      'schedule': schedule.map((row) => row.toJson()).toList(),
  };

  Debt copyWith({
    int? outstandingMinor,
    int? duePrincipalMinor,
    int? dueCostsMinor,
    bool clearDue = false,
    bool? archived,
    List<DebtInstallment>? schedule,
    required int revision,
  }) => Debt(
    id: id,
    name: name,
    type: type,
    counterparty: counterparty,
    accountId: accountId,
    currency: currency,
    originalMinor: originalMinor,
    outstandingMinor: outstandingMinor ?? this.outstandingMinor,
    due: schedule != null
        ? schedule.firstOrNull?.date
        : (clearDue ? null : due),
    duePrincipalMinor: schedule != null
        ? (schedule.firstOrNull?.principal ?? 0)
        : (duePrincipalMinor ?? this.duePrincipalMinor),
    dueCostsMinor: schedule != null
        ? (schedule.firstOrNull?.costs ?? 0)
        : (dueCostsMinor ?? this.dueCostsMinor),
    note: note,
    archived: archived ?? this.archived,
    revision: revision,
    schedule: schedule ?? this.schedule,
  );
}
