import 'dart:math';

import 'planned_payment.dart';

enum IncomeKind {
  salary,
  advance,
  freelance,
  business,
  extra,
  irregular,
  custom,
}

enum IncomePeriod {
  weekly,
  fortnightly,
  monthly,
  twiceMonthly,
  irregular,
  custom,
}

class IncomeSource {
  const IncomeSource({
    required this.id,
    required this.name,
    required this.accountId,
    required this.amountMinor,
    required this.kind,
    required this.period,
    required this.due,
    required this.anchorDay,
    this.secondDay = 15,
    this.intervalDays = 30,
    this.salaryId,
    this.includeInBudget = true,
    this.remind = true,
    this.automatic = false,
    this.archived = false,
    this.revision = 0,
  });

  factory IncomeSource.fromJson(Map<String, dynamic> row) => IncomeSource(
    id: row['id'] as String,
    name: row['name'] as String,
    accountId: row['account_id'] as String,
    amountMinor: row['amount_minor'] as int,
    kind: IncomeKind.values.byName(row['kind'] as String),
    period: IncomePeriod.values.byName(row['period'] as String),
    due: row['due'] == null ? null : DateTime.parse(row['due'] as String),
    anchorDay: row['anchor_day'] as int,
    secondDay: row['second_day'] as int,
    intervalDays: row['interval_days'] as int,
    salaryId: row['salary_id'] as String?,
    includeInBudget: row['include_in_budget'] as bool,
    remind: row['remind'] as bool,
    automatic: row['automatic'] as bool,
    archived: row['archived'] as bool,
    revision: row['revision'] as int,
  );

  final String id;
  final String name;
  final String accountId;
  final int amountMinor;
  final IncomeKind kind;
  final IncomePeriod period;
  final DateTime? due;
  final int anchorDay;
  final int secondDay;
  final int intervalDays;
  final String? salaryId;
  final bool includeInBudget;
  final bool remind;
  final bool automatic;
  final bool archived;
  final int revision;

  String get category => switch (kind) {
    IncomeKind.salary || IncomeKind.advance => 'salary',
    IncomeKind.freelance => 'freelance',
    IncomeKind.business => 'business',
    _ => 'otherIncome',
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'account_id': accountId,
    'amount_minor': amountMinor,
    'kind': kind.name,
    'period': period.name,
    'due': due?.toIso8601String(),
    'anchor_day': anchorDay,
    'second_day': secondDay,
    'interval_days': intervalDays,
    'salary_id': salaryId,
    'include_in_budget': includeInBudget,
    'remind': remind,
    'automatic': automatic,
    'archived': archived,
    'revision': revision,
  };

  IncomeSource revised(DateTime? date, int revision) => IncomeSource.fromJson({
    ...toJson(),
    'due': date?.toIso8601String(),
    'revision': revision,
  });

  DateTime? nextAfter(DateTime date) {
    final day = calendarDay(date);
    DateTime inMonth(int offset, int anchor) {
      final last = DateTime.utc(day.year, day.month + offset + 1, 0).day;
      return DateTime.utc(day.year, day.month + offset, min(anchor, last));
    }

    return switch (period) {
      IncomePeriod.weekly => day.add(const Duration(days: 7)),
      IncomePeriod.fortnightly => day.add(const Duration(days: 14)),
      IncomePeriod.monthly => inMonth(1, anchorDay),
      IncomePeriod.twiceMonthly => [
        inMonth(0, min(anchorDay, secondDay)),
        inMonth(0, max(anchorDay, secondDay)),
        inMonth(1, min(anchorDay, secondDay)),
      ].firstWhere((candidate) => candidate.isAfter(day)),
      IncomePeriod.irregular => null,
      IncomePeriod.custom => day.add(Duration(days: intervalDays)),
    };
  }
}
