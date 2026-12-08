import 'dart:math' as math;

import 'monthly_activity.dart';
import 'offline_journal.dart';

enum ActivityPeriod {
  today,
  yesterday,
  week,
  month,
  quarter,
  halfYear,
  year,
  all,
  custom,
}

/// Local calendar dates, inclusive. Calendar arithmetic avoids DST drift.
typedef ActivityWindow = ({DateTime from, DateTime through});

DateTime activityDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);
DateTime _shift(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

ActivityWindow activityWindow(
  ActivityPeriod period,
  DateTime now, {
  DateTime? first,
}) {
  final today = activityDay(now);
  final from = switch (period) {
    ActivityPeriod.today || ActivityPeriod.custom => today,
    ActivityPeriod.yesterday => _shift(today, -1),
    ActivityPeriod.week => _shift(today, 1 - today.weekday),
    ActivityPeriod.month => DateTime(today.year, today.month),
    ActivityPeriod.quarter => DateTime(
      today.year,
      (today.month - 1) ~/ 3 * 3 + 1,
    ),
    ActivityPeriod.halfYear => DateTime(today.year, today.month <= 6 ? 1 : 7),
    ActivityPeriod.year => DateTime(today.year),
    ActivityPeriod.all => first == null ? today : activityDay(first),
  };
  return (
    from: from,
    through: period == ActivityPeriod.yesterday ? from : today,
  );
}

int _dayCount(DateTime start, DateTime end) =>
    DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
    1;

ActivityWindow previousActivityWindow(
  ActivityWindow window, {
  required bool month,
}) {
  if (month) {
    final start = DateTime(window.from.year, window.from.month - 1);
    final last = DateTime(window.from.year, window.from.month, 0).day;
    return (
      from: start,
      through: DateTime(
        start.year,
        start.month,
        math.min(window.through.day, last),
      ),
    );
  }
  final length = _dayCount(window.from, window.through);
  return (from: _shift(window.from, -length), through: _shift(window.from, -1));
}

class AdvancedActivity {
  AdvancedActivity(
    LedgerSnapshot snapshot,
    ActivityWindow window,
    DateTime now,
    String currency, {
    String? accountId,
    bool? cashOnly,
  }) : days = _dayCount(window.from, window.through) {
    final accounts = {
      for (final account in snapshot.accounts)
        if (account['currency'] == currency &&
            (accountId == null || account['id'] == accountId) &&
            (cashOnly == null ||
                (account['account_type'] == 'cash') == cashOnly))
          account['id']: account,
    };
    for (final account in accounts.values) {
      if (account['archived'] == true) continue;
      final balance = BigInt.from(account['balance_minor'] as int);
      netWorth += balance;
      if (account['goal_target_minor'] != null) savings += balance;
    }
    for (final debt in snapshot.debts) {
      if (!accounts.containsKey(debt.accountId)) continue;
      final balance = BigInt.from(debt.outstandingMinor);
      netWorth += debt.moneyLent ? balance : -balance;
      if (!debt.moneyLent) obligations += balance;
    }

    final end = _shift(window.through, 1);
    for (final row in snapshot.operations) {
      if (!accounts.containsKey(row['account_id'])) continue;
      final date = DateTime.tryParse(row['occurred_at'] as String? ?? '')
          ?.toLocal();
      if (date == null ||
          date.isBefore(window.from) ||
          !date.isBefore(end) ||
          date.isAfter(now)) {
        continue;
      }
      final amount = BigInt.from(row['amount_minor'] as int);
      final day = activityDay(date);
      switch (row['kind']) {
        case 'debt_cost_out':
          interest += BigInt.from(row['interest_minor'] as int? ?? 0);
          fees += BigInt.from(row['fee_minor'] as int? ?? 0);
        case 'income':
          income += amount;
          (incomeCategories[activityCategory(row)] ??= []).add(row);
          incomeByDay.update(
            day,
            (sum) => sum + amount,
            ifAbsent: () => amount,
          );
        case 'expense':
          expenses += amount;
          (expenseCategories[activityCategory(row)] ??= []).add(row);
          (expensesByDay[day] ??= []).add(row);
          spendingByWeekday.update(
            day.weekday,
            (sum) => sum + amount,
            ifAbsent: () => amount,
          );
          if (amount > largest) largest = amount;
          purchases++;
      }
    }
  }

  final int days;
  final expenseCategories = <String, List<JournalEntry>>{};
  final incomeCategories = <String, List<JournalEntry>>{};
  final expensesByDay = <DateTime, List<JournalEntry>>{};
  final incomeByDay = <DateTime, BigInt>{};
  final spendingByWeekday = <int, BigInt>{};
  BigInt income = BigInt.zero;
  BigInt expenses = BigInt.zero;
  BigInt interest = BigInt.zero;
  BigInt fees = BigInt.zero;
  BigInt savings = BigInt.zero;
  BigInt obligations = BigInt.zero;
  BigInt netWorth = BigInt.zero;
  BigInt largest = BigInt.zero;
  int purchases = 0;

  BigInt get average => purchases == 0
      ? BigInt.zero
      : (expenses * BigInt.two + BigInt.from(purchases)) ~/
            BigInt.from(purchases * 2);
  int get noSpendDays => days - expensesByDay.length;

  static BigInt total(Iterable<JournalEntry> rows) => rows.fold(
    BigInt.zero,
    (sum, row) => sum + BigInt.from(row['amount_minor'] as int),
  );

  int? get largestWeekday {
    final ranked = spendingByWeekday.entries.toList()
      ..sort((a, b) {
        final result = b.value.compareTo(a.value);
        return result == 0 ? a.key.compareTo(b.key) : result;
      });
    return ranked.firstOrNull?.key;
  }
}
