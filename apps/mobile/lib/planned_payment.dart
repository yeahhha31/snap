import 'dart:math';

import 'debt.dart';

enum PaymentPeriod {
  once,
  daily,
  weekly,
  fortnightly,
  monthly,
  quarterly,
  semiannual,
  yearly,
  custom,
}

enum PaymentCategory {
  rent,
  utilities,
  internet,
  mobile,
  insurance,
  education,
  sport,
  transport,
  taxes,
  medical,
  other,
}

enum PaymentAction { confirm, skip }

DateTime calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

class PlannedPayment {
  const PlannedPayment({
    required this.id,
    required this.name,
    required this.accountId,
    required this.amountMinor,
    required this.due,
    required this.anchorDay,
    required this.period,
    this.intervalDays = 1,
    this.category = PaymentCategory.other,
    this.paused = false,
    this.requiredPayment = true,
    this.includeInBudget = true,
    this.archived = false,
    this.revision = 0,
  });

  factory PlannedPayment.fromJson(Map<String, dynamic> row) => PlannedPayment(
    id: row['id'] as String,
    name: row['name'] as String,
    accountId: row['account_id'] as String,
    amountMinor: row['amount_minor'] as int,
    due: DateTime.parse(row['due'] as String),
    anchorDay: row['anchor_day'] as int,
    period: PaymentPeriod.values.byName(row['period'] as String),
    intervalDays: row['interval_days'] as int,
    category: PaymentCategory.values.byName(
      row['category'] as String? ?? 'other',
    ),
    paused: row['paused'] as bool? ?? false,
    requiredPayment: row['required'] as bool,
    includeInBudget: row['include_in_budget'] as bool,
    archived: row['archived'] as bool,
    revision: row['revision'] as int,
  );

  final String id;
  final String name;
  final String accountId;
  final int amountMinor;
  final DateTime due;
  final int anchorDay;
  final PaymentPeriod period;
  final int intervalDays;
  final PaymentCategory category;
  final bool paused;
  final bool requiredPayment;
  final bool includeInBudget;
  final bool archived;
  final int revision;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'account_id': accountId,
    'amount_minor': amountMinor,
    'due': due.toIso8601String(),
    'anchor_day': anchorDay,
    'period': period.name,
    'interval_days': intervalDays,
    'category': category.name,
    'paused': paused,
    'required': requiredPayment,
    'include_in_budget': includeInBudget,
    'archived': archived,
    'revision': revision,
  };

  PlannedPayment copyWith({DateTime? due, bool? archived, int? revision}) =>
      PlannedPayment(
        id: id,
        name: name,
        accountId: accountId,
        amountMinor: amountMinor,
        due: due ?? this.due,
        anchorDay: anchorDay,
        period: period,
        intervalDays: intervalDays,
        category: category,
        paused: paused,
        requiredPayment: requiredPayment,
        includeInBudget: includeInBudget,
        archived: archived ?? this.archived,
        revision: revision ?? this.revision,
      );

  int get _days => switch (period) {
    PaymentPeriod.daily => 1,
    PaymentPeriod.weekly => 7,
    PaymentPeriod.fortnightly => 14,
    PaymentPeriod.custom => intervalDays,
    _ => 0,
  };

  int get _months => switch (period) {
    PaymentPeriod.monthly => 1,
    PaymentPeriod.quarterly => 3,
    PaymentPeriod.semiannual => 6,
    PaymentPeriod.yearly => 12,
    _ => 0,
  };

  DateTime _afterMonths(int months) {
    final lastDay = DateTime.utc(due.year, due.month + months + 1, 0).day;
    return DateTime.utc(due.year, due.month + months, min(lastDay, anchorDay));
  }

  PlannedPayment advance() => switch (period) {
    PaymentPeriod.once => copyWith(archived: true, revision: revision + 1),
    _ => copyWith(
      due: _days == 0 ? _afterMonths(_months) : due.add(Duration(days: _days)),
      revision: revision + 1,
    ),
  };

  int occurrencesThrough(DateTime lastDay) {
    final end = calendarDay(lastDay);
    if (archived || paused || due.isAfter(end)) return 0;
    if (period == PaymentPeriod.once) return 1;
    if (_days > 0) return 1 + end.difference(due).inDays ~/ _days;
    final monthsBetween = (end.year - due.year) * 12 + end.month - due.month;
    final periods = monthsBetween ~/ _months;
    if (periods == 0) return 1;
    return _afterMonths(periods * _months).isAfter(end) ? periods : periods + 1;
  }
}

/// Accounts with a goal already hold reserved savings outside the budget.
Map<String, ({BigInt free, BigInt reserved, BigInt daily})> monthBudget({
  required Iterable<Map<String, dynamic>> accounts,
  required Iterable<PlannedPayment> payments,
  required DateTime today,
  Iterable<Debt> debts = const [],
  Map<String, DateTime> through = const {},
}) {
  final currentDay = calendarDay(today);
  final monthEnd = DateTime.utc(today.year, today.month + 1, 0);
  DateTime lastDay(String currency) {
    final candidate = calendarDay(through[currency] ?? monthEnd);
    return candidate.isBefore(currentDay) ? currentDay : candidate;
  }

  final eligible = {
    for (final account in accounts)
      if (account['archived'] != true &&
          account['goal_target_minor'] == null &&
          account['include_in_budget'] == true)
        account['id']: account,
  };
  final balances = <String, BigInt>{};
  for (final account in eligible.values) {
    final currency = account['currency'] as String;
    balances[currency] =
        (balances[currency] ?? BigInt.zero) +
        BigInt.from(account['balance_minor'] as int);
  }
  final reserves = <String, BigInt>{};
  for (final payment in payments) {
    if (!payment.includeInBudget) continue;
    final account = eligible[payment.accountId];
    if (account == null) continue;
    final currency = account['currency'] as String;
    reserves[currency] =
        (reserves[currency] ?? BigInt.zero) +
        BigInt.from(payment.amountMinor) *
            BigInt.from(payment.occurrencesThrough(lastDay(currency)));
  }
  for (final debt in debts) {
    final account = eligible[debt.accountId];
    final due = debt.due;
    if (debt.moneyLent ||
        debt.archived ||
        due == null ||
        due.isAfter(lastDay(debt.currency)) ||
        account?['currency'] != debt.currency) {
      continue;
    }
    final reserve = debt.schedule.isEmpty
        ? BigInt.from(debt.duePrincipalMinor) + BigInt.from(debt.dueCostsMinor)
        : debt.schedule
              .where((row) => !row.date.isAfter(lastDay(debt.currency)))
              .fold(
                BigInt.zero,
                (total, row) =>
                    total + BigInt.from(row.principal) + BigInt.from(row.costs),
              );
    reserves.update(
      debt.currency,
      (current) => current + reserve,
      ifAbsent: () => reserve,
    );
  }
  return balances.map((currency, balance) {
    final reserved = reserves[currency] ?? BigInt.zero;
    final free = balance - reserved;
    final remaining = BigInt.from(
      lastDay(currency).difference(currentDay).inDays + 1,
    );
    return MapEntry(currency, (
      free: free,
      reserved: reserved,
      daily: (free - free % remaining) ~/ remaining,
    ));
  });
}
