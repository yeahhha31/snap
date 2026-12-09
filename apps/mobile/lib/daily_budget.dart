import 'income_source.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

enum DailyBudgetMode { automatic, fixed, economy }

enum BudgetHorizon { monthEnd, nextIncome, custom }

class DailyBudgetSettings {
  const DailyBudgetSettings({
    this.mode = DailyBudgetMode.automatic,
    this.horizon = BudgetHorizon.monthEnd,
    this.fixed = const {},
    this.reservePercent = 10,
    this.customEnd,
  });

  factory DailyBudgetSettings.fromJson(Map<String, dynamic> row) =>
      DailyBudgetSettings(
        mode: DailyBudgetMode.values.byName(row['mode'] as String),
        horizon: BudgetHorizon.values.byName(row['horizon'] as String),
        fixed: (row['fixed'] as Map<String, dynamic>).cast<String, int>(),
        reservePercent: (row['reserve_percent'] as int).clamp(0, 100),
        customEnd: DateTime.tryParse(row['custom_end'] as String? ?? ''),
      );

  final DailyBudgetMode mode;
  final BudgetHorizon horizon;
  final Map<String, int> fixed;
  final int reservePercent;
  final DateTime? customEnd;

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'horizon': horizon.name,
    'fixed': fixed,
    'reserve_percent': reservePercent,
    'custom_end': customEnd?.toIso8601String(),
  };

  Map<String, DateTime> endDates(
    Iterable<JournalEntry> accounts,
    Iterable<IncomeSource> sources,
    DateTime now,
  ) {
    final today = calendarDay(now);
    final currencies = {
      for (final account in accounts)
        if (account['archived'] != true &&
            account['include_in_budget'] == true &&
            account['goal_target_minor'] == null)
          account['id']: account['currency'] as String,
    };
    if (horizon == BudgetHorizon.custom &&
        customEnd != null &&
        !customEnd!.isBefore(today)) {
      return {for (final currency in currencies.values) currency: customEnd!};
    }
    if (horizon != BudgetHorizon.nextIncome) return {};
    final result = <String, DateTime>{};
    for (final source in sources) {
      final currency = currencies[source.accountId];
      final date = source.due;
      if (currency == null ||
          date == null ||
          source.archived ||
          !source.includeInBudget ||
          !date.isAfter(today)) {
        continue;
      }
      // The period stops the day before the expected receipt. The receipt
      // itself only changes available funds after confirmation.
      final end = date.subtract(const Duration(days: 1));
      if (result[currency]?.isBefore(end) != true) result[currency] = end;
    }
    return result;
  }

  BigInt dailyAmount(BigInt safeAmount, String currency) {
    if (safeAmount.isNegative) return safeAmount;
    return switch (mode) {
      DailyBudgetMode.automatic => safeAmount,
      DailyBudgetMode.fixed => switch (fixed[currency]) {
        final int value when value >= 0 && BigInt.from(value) < safeAmount =>
          BigInt.from(value),
        _ => safeAmount,
      },
      DailyBudgetMode.economy =>
        safeAmount * BigInt.from(100 - reservePercent) ~/ BigInt.from(100),
    };
  }
}
