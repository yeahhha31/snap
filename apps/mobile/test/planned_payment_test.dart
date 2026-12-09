import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/planned_payment.dart';
import 'package:snap_mobile/subscription_details.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

PlannedPayment payment({
  String id = 'rent',
  String account = 'cash',
  DateTime? due,
  int amount = 10000,
  PaymentPeriod period = PaymentPeriod.monthly,
  bool include = true,
}) => PlannedPayment(
  id: id,
  name: id,
  accountId: account,
  amountMinor: amount,
  due: due ?? DateTime.utc(2027, 1, 31),
  anchorDay: due?.day ?? 31,
  period: period,
  includeInBudget: include,
);

Map<String, dynamic> account(String id, int amount, {bool goal = false}) => {
  'id': id,
  'currency': 'EUR',
  'balance_minor': amount,
  'opening_minor': amount,
  'include_in_budget': true,
  if (goal) 'goal_target_minor': 30000,
};

void main() {
  test('monthly due dates preserve the original day after a short month', () {
    final feb = payment().advance();
    expect(feb.due, DateTime.utc(2027, 2, 28));
    expect(feb.advance().due, DateTime.utc(2027, 3, 31));
    expect(feb.occurrencesThrough(DateTime(2027, 3, 30)), 1);
    expect(feb.occurrencesThrough(DateTime(2027, 3, 31)), 2);
    expect(
      payment(
        due: DateTime.utc(2028, 2, 29),
        period: PaymentPeriod.yearly,
      ).advance().due,
      DateTime.utc(2029, 2, 28),
    );
    expect(
      payment(period: PaymentPeriod.weekly)
          .occurrencesThrough(DateTime(2027, 2, 14)),
      3,
    );
  });

  test('paused and completed one-off schedules reserve nothing', () {
    final planned = payment(period: PaymentPeriod.once);
    final rows = planned.toJson();
    final paused = PlannedPayment.fromJson({...rows, 'paused': true});
    final end = DateTime.utc(2027, 1, 31);
    expect(planned.occurrencesThrough(end), 1);
    expect(paused.occurrencesThrough(end), 0);
    expect(planned.advance().occurrencesThrough(end), 0);
    expect(paused.copyWith(revision: 1).paused, true);
  });

  test('budget reserves overdue and upcoming payments exactly once', () {
    final before = monthBudget(
      accounts: [account('cash', 20000), account('savings', 90000, goal: true)],
      payments: [
        payment(due: DateTime.utc(2027, 1, 30), amount: 10501),
        payment(id: 'skip-budget', amount: 90000, include: false),
        payment(id: 'from-savings', account: 'savings', amount: 90000),
        payment(id: 'archived').copyWith(archived: true),
        payment(id: 'future', due: DateTime.utc(2027, 3, 1)),
      ],
      today: DateTime(2027, 2, 27),
    )['EUR']!;
    expect(before.reserved, BigInt.from(21002));
    expect(before.free, BigInt.from(-1002));
    expect(before.daily, BigInt.from(-501));

    final lastDay = monthBudget(
      accounts: [account('cash', 0)],
      payments: [payment(due: DateTime.utc(2027, 2, 28), amount: 1)],
      today: DateTime(2027, 2, 28),
    )['EUR']!;
    expect(lastDay.daily, BigInt.from(-1));
  });

  test(
    'payment confirmation is atomic and repeated after restart only once',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-payment-');
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      OfflineJournal open() => OfflineJournal.open(
        '${directory.path}/snap.db',
        key,
        factory: databaseFactoryFfi,
      );
      final journal = open();
      final ledger = LocalLedger(() async => journal);
      await ledger.createAccount(account('cash', 20000));
      expect((await ledger.read())!.payments, isEmpty);
      await ledger.savePayment(payment());
      final scheduled = (await ledger.read())!.payments.single;
      final now = DateTime.utc(2027, 1, 31, 11);
      await expectLater(
        ledger.resolvePayment(
          scheduled,
          PaymentAction.confirm,
          amountMinor: 0,
          now: now,
        ),
        throwsA(LedgerInvalid.operation),
      );
      expect((await ledger.read())!.payments.single.due, scheduled.due);

      await Future.wait([
        ledger.resolvePayment(
          scheduled,
          PaymentAction.confirm,
          amountMinor: 9800,
          now: now,
        ),
        ledger.resolvePayment(
          scheduled,
          PaymentAction.confirm,
          amountMinor: 9800,
          now: now,
        ),
      ]);
      await journal.close();
      final reopened = open();
      addTearDown(reopened.close);
      final restored = LocalLedger(() async => reopened);
      await restored.resolvePayment(scheduled, PaymentAction.confirm, now: now);
      final paid = (await restored.read())!;
      expect(paid.payments.single.due, DateTime.utc(2027, 2, 28));
      expect(paid.accounts.single['balance_minor'], 10200);
      expect(paid.operations.single['amount_minor'], 9800);
      await restored.resolvePayment(paid.payments.single, PaymentAction.skip);
      final skipped = (await restored.read())!;
      expect(skipped.payments.single.due, DateTime.utc(2027, 3, 31));
      expect(skipped.operations, hasLength(1));
    },
  );

  test(
    'automatic payment waits for funds and records only once after funding',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp(
        'snap-payment-auto-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      final journal = OfflineJournal.open(
        '${directory.path}/snap.db',
        key,
        factory: databaseFactoryFfi,
      );
      final ledger = LocalLedger(() async => journal);
      addTearDown(journal.close);
      await ledger.createAccount(account('cash', 2000));
      final initial = PlannedPayment.fromJson({
        ...payment().toJson(),
        'automatic': true,
        'notify_on_completion': true,
        'reminder_days': 3,
      });
      await expectLater(
        ledger.savePayment(initial),
        throwsA(LedgerInvalid.payment),
      );
      ledger.bindPlusAccess(() => true);
      await ledger.savePayment(initial);
      expect(initial.shouldRemindOn(DateTime.utc(2027, 1, 28)), isTrue);
      await ledger.recordDuePayments(DateTime.utc(2027, 1, 31));
      final pending = (await ledger.read())!;
      expect(pending.payments.single.waitingForFunds, isTrue);
      expect(pending.accounts.single['balance_minor'], 2000);
      expect(pending.operations, isEmpty);
      await ledger.record({
        'client_id': 'funding',
        'account_id': 'cash',
        'kind': 'income',
        'amount_minor': 9500,
        'occurred_at': '2027-02-01T10:00:00Z',
      });
      await Future.wait([
        ledger.recordDuePayments(DateTime.utc(2027, 2, 1)),
        ledger.recordDuePayments(DateTime.utc(2027, 2, 1)),
      ]);
      final paid = (await ledger.read())!;
      expect(paid.payments.single.waitingForFunds, isFalse);
      expect(paid.payments.single.due, DateTime.utc(2027, 2, 28));
      expect(paid.accounts.single['balance_minor'], 1500);
      final posting = paid.operations.first;
      expect(posting['show_completion'], isTrue);
      expect(paid.operations, hasLength(2));

      await ledger.resolvePayment(
        paid.payments.single,
        PaymentAction.postpone,
        now: DateTime.utc(2027, 2, 1),
        postponeTo: DateTime.utc(2027, 3, 10),
      );
      final postponed = (await ledger.read())!.payments.single;
      expect(postponed.due, DateTime.utc(2027, 3, 10));
      expect((await ledger.read())!.operations, hasLength(2));
      await ledger.resolvePayment(postponed, PaymentAction.cancel);
      expect((await ledger.read())!.payments.single.cancelled, isTrue);
      expect((await ledger.read())!.operations, hasLength(2));
    },
  );

  test(
    'subscription currency and user-entered price changes are preserved',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp(
        'snap-subscription-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      final journal = OfflineJournal.open(
        '${directory.path}/snap.db',
        key,
        factory: databaseFactoryFfi,
      );
      addTearDown(journal.close);
      final ledger = LocalLedger(() async => journal);
      await ledger.createAccount(account('cash', 2000));
      final trial = DateTime.utc(2027, 1, 25);
      final details = SubscriptionDetails(
        service: 'spotify',
        trialEnds: trial,
        managementLink: 'https://example.test/plan',
      );
      final subscription = payment(
        id: 'music',
        amount: 1099,
      ).copyWith(subscription: details);
      await ledger.savePayment(subscription);
      final saved = (await ledger.read())!.payments.single;
      expect(saved.subscription!.managementLink, 'https://example.test/plan');
      expect(saved.subscription!.trialEnds, trial);
      expect(saved.estimatedAnnualCost(), BigInt.from(13188));
      await ledger.savePayment(saved, expectedRevision: saved.revision);
      final unchanged = (await ledger.read())!.payments.single;
      expect(unchanged.subscription!.prices, hasLength(1));
      await ledger.savePayment(
        PlannedPayment.fromJson({...unchanged.toJson(), 'amount_minor': 1199}),
        expectedRevision: unchanged.revision,
      );
      final snapshot = (await ledger.read())!;
      expect(snapshot.operations, isEmpty);
      expect(
        snapshot.payments.single.subscription!.prices.map(
          (price) => (price.amountMinor, price.currency),
        ),
        [(1099, 'EUR'), (1199, 'EUR')],
      );
    },
  );
}
