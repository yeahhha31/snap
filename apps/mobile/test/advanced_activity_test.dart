import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/advanced_activity.dart';
import 'package:snap_mobile/offline_journal.dart';

void main() {
  test(
    'matched month comparison, account currency, calendar and loan costs',
    () {
      final now = DateTime(2028, 3, 5, 12);
      final window = activityWindow(ActivityPeriod.month, now);
      final previous = previousActivityWindow(window, month: true);
      expect(previous, (
        from: DateTime(2028, 2, 1),
        through: DateTime(2028, 2, 5),
      ));
      final data = LedgerSnapshot(
        accounts: [
          {
            'id': 'cash',
            'currency': 'EUR',
            'balance_minor': 100,
            'account_type': 'cash',
          },
          {'id': 'other', 'currency': 'USD', 'balance_minor': 150},
        ],
        operations: [
          {
            'account_id': 'cash',
            'kind': 'expense',
            'amount_minor': 301,
            'occurred_at': DateTime(2028, 3, 1).toIso8601String(),
          },
          {
            'account_id': 'cash',
            'kind': 'expense',
            'amount_minor': 600,
            'occurred_at': DateTime(2028, 3, 1).toIso8601String(),
          },
          {
            'account_id': 'other',
            'kind': 'expense',
            'amount_minor': 900,
            'occurred_at': DateTime(2028, 3, 1).toIso8601String(),
          },
          {
            'account_id': 'cash',
            'kind': 'transfer',
            'amount_minor': 200,
            'occurred_at': DateTime(2028, 3, 2).toIso8601String(),
          },
          {
            'account_id': 'cash',
            'kind': 'debt_cost_out',
            'amount_minor': 50,
            'interest_minor': 40,
            'fee_minor': 10,
            'occurred_at': DateTime(2028, 3, 2).toIso8601String(),
          },
          {
            'account_id': 'cash',
            'kind': 'expense',
            'amount_minor': 999,
            'occurred_at': DateTime(2028, 3, 6).toIso8601String(),
          },
        ],
        syncedAt: now,
      );
      final report = AdvancedActivity(data, window, now, 'EUR', cashOnly: true);
      expect(report.expenses, BigInt.from(901));
      expect(report.average, BigInt.from(451));
      expect(report.largest, BigInt.from(600));
      expect(report.noSpendDays, 4);
      expect(report.expensesByDay.keys, [DateTime(2028, 3, 1)]);
      expect(report.interest, BigInt.from(40));
      expect(report.fees, BigInt.from(10));
      expect(report.largestWeekday, DateTime.wednesday);
    },
  );
}
