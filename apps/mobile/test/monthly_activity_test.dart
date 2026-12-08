import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/monthly_activity.dart';
import 'package:snap_mobile/offline_journal.dart';

void main() {
  test('monthly activity groups expenses in their account currency', () {
    final now = DateTime(2028, 2, 15, 12);
    JournalEntry entry(
      String type,
      String account,
      int amount,
      DateTime date,
    ) => {
      'kind': type,
      'account_id': account,
      'amount_minor': amount,
      'occurred_at': date.toUtc().toIso8601String(),
    };
    final activity = MonthlyActivity(
      [
        {'id': 'cash', 'currency': 'EUR'},
        {'id': 'card', 'currency': 'USD', 'archived': true},
      ],
      [
        {
          ...entry('expense', 'cash', 200, DateTime(2028, 2, 1)),
          'category': 'groceries',
        },
        entry('expense', 'cash', 100, now),
        {...entry('expense', 'card', 830, now), 'payment_category': 'internet'},
        entry('income', 'cash', 1500, now),
        entry('debt_cost_out', 'cash', 50, now),
        entry('debt_in', 'cash', 2000, now),
        entry('transfer', 'cash', 600, now),
        entry('expense', 'cash', 400, DateTime(2028, 1, 31, 23, 59)),
        entry('expense', 'cash', 500, now.add(const Duration(seconds: 1))),
      ],
      now,
    );

    expect(activity.totals['EUR'], (
      income: BigInt.from(1500),
      expenses: BigInt.from(300),
    ));
    expect(activity.totals['USD'], (
      income: BigInt.zero,
      expenses: BigInt.from(830),
    ));
    expect(activity.expenses['EUR']!.keys, ['groceries', 'none']);
    expect(activity.expenses['USD']!.keys, ['payment/internet']);
  });
}
