import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/income_source.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/planned_payment.dart';
import 'package:snap_mobile/snap_reminders.dart';

void main() {
  test(
    'notification planning uses local time, preferences and archived accounts',
    () {
      final now = DateTime(2027, 1, 25, 12);
      final ledger = LedgerSnapshot(
        syncedAt: now,
        accounts: [
          {'id': 'cash', 'currency': 'EUR'},
          {'id': 'archive', 'currency': 'EUR', 'archived': true},
        ],
        incomeSources: [
          IncomeSource(
            id: 'salary',
            name: 'Salary',
            accountId: 'cash',
            amountMinor: 50000,
            kind: IncomeKind.salary,
            period: IncomePeriod.monthly,
            due: DateTime.utc(2027, 1, 28),
            anchorDay: 28,
          ),
        ],
        payments: [
          for (final id in ['cash', 'archive'])
            PlannedPayment(
              id: id,
              name: id,
              accountId: id,
              amountMinor: 400,
              due: DateTime.utc(2027, 1, 29),
              anchorDay: 29,
              period: PaymentPeriod.monthly,
              reminderDays: id == 'cash' ? 3 : 1,
            ),
        ],
        operations: [],
      );
      final planned = planReminders(
        ledger,
        now,
        enabled: {ReminderKind.income, ReminderKind.payments},
        hour: 9,
        minute: 30,
      );
      expect(planned.map((item) => (item.kind, item.when)), [
        (ReminderKind.payments, DateTime(2027, 1, 26, 9, 30)),
        (ReminderKind.income, DateTime(2027, 1, 28, 9, 30)),
      ]);
      expect(
        planReminders(ledger, now, enabled: {}, hour: 9, minute: 30),
        isEmpty,
      );
    },
  );
}
