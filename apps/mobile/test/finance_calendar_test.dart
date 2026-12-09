import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/finance_calendar.dart';
import 'package:snap_mobile/income_source.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/planned_payment.dart';
import 'package:snap_mobile/subscription_details.dart';

void main() {
  test(
    'calendar separates posted activity from recurring dates and trial end',
    () {
      final snapshot = LedgerSnapshot(
        syncedAt: DateTime.utc(2027, 1, 25),
        accounts: [
          {'id': 'cash', 'currency': 'EUR'},
          {'id': 'archived', 'currency': 'USD', 'archived': true},
        ],
        operations: [
          {
            'name': 'Booked',
            'kind': 'expense',
            'account_id': 'archived',
            'occurred_at': '2027-02-02T12:00:00Z',
            'amount_minor': 300,
          },
        ],
        payments: [
          PlannedPayment(
            id: 'music',
            name: 'Music',
            accountId: 'cash',
            amountMinor: 1200,
            due: DateTime.utc(2027, 1, 31),
            anchorDay: 31,
            period: PaymentPeriod.monthly,
            subscription: SubscriptionDetails(
              trialEnds: DateTime.utc(2027, 2, 4),
            ),
          ),
          PlannedPayment(
            id: 'paused',
            name: 'Paused',
            accountId: 'cash',
            amountMinor: 200,
            due: DateTime.utc(2027, 2, 3),
            anchorDay: 3,
            period: PaymentPeriod.once,
            paused: true,
          ),
        ],
        incomeSources: [
          IncomeSource(
            id: 'pay',
            name: 'Salary',
            accountId: 'cash',
            amountMinor: 50000,
            kind: IncomeKind.salary,
            period: IncomePeriod.weekly,
            due: DateTime.utc(2027, 2, 9),
            anchorDay: 9,
          ),
        ],
      );
      final events = financeCalendar(
        snapshot,
        DateTime.utc(2027, 2, 1),
        DateTime.utc(2027, 2, 28),
      );
      expect(
        events.map((event) => (event.day.day, event.kind, event.currency)),
        [
          (2, CalendarEventKind.actual, 'USD'),
          (4, CalendarEventKind.trial, 'EUR'),
          (9, CalendarEventKind.income, 'EUR'),
          (16, CalendarEventKind.income, 'EUR'),
          (23, CalendarEventKind.income, 'EUR'),
          (28, CalendarEventKind.subscription, 'EUR'),
        ],
      );
      expect(events.first.amount, BigInt.from(-300));
      expect(events[1].amount, isNull);
      expect(events.last.amount, BigInt.from(-1200));
    },
  );
}
