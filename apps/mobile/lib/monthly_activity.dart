import 'finance_categories.dart';
import 'offline_journal.dart';

typedef MonthTotals = ({BigInt income, BigInt expenses});

/// Calendar-month ordinary income and expenses, with no cross-currency sums.
class MonthlyActivity {
  MonthlyActivity(
    Iterable<JournalEntry> accounts,
    Iterable<JournalEntry> operations,
    DateTime now, {
    DateTime? start,
  }) {
    final currencies = {
      for (final account in accounts)
        account['id']: account['currency'] as String,
    };
    final from = start ?? DateTime(now.year, now.month);
    for (final row in operations) {
      final kind = row['kind'];
      if (kind != 'income' && kind != 'expense') continue;
      final currency = currencies[row['account_id']];
      final date = DateTime.tryParse(row['occurred_at'] as String? ?? '')
          ?.toLocal();
      if (currency == null ||
          date == null ||
          date.isBefore(from) ||
          date.isAfter(now)) {
        continue;
      }
      final amount = BigInt.from(row['amount_minor'] as int);
      final previous =
          totals[currency] ?? (income: BigInt.zero, expenses: BigInt.zero);
      totals[currency] = (
        income: previous.income + (kind == 'income' ? amount : BigInt.zero),
        expenses:
            previous.expenses + (kind == 'expense' ? amount : BigInt.zero),
      );
      if (kind == 'expense') {
        (expenses[currency] ??= {})
            .putIfAbsent(activityCategory(row), () => [])
            .add(row);
      }
    }
  }

  final totals = <String, MonthTotals>{};
  final expenses = <String, Map<String, List<JournalEntry>>>{};
}

String activityCategory(JournalEntry row) {
  final category = row['category'] as String?;
  if (categoriesFor(row['kind'] as String).contains(category)) return category!;
  final planned = row['payment_category'] as String?;
  return planned == null ? 'none' : 'payment/$planned';
}
