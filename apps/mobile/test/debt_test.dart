import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/debt.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/planned_payment.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'debt settlement changes cash and obligation atomically and persists',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-debt-');
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      OfflineJournal open() => OfflineJournal.open(
        '${directory.path}/snap.db',
        key,
        factory: databaseFactoryFfi,
      );
      final journal = open();
      final ledger = LocalLedger(() async => journal);
      await ledger.createAccount({
        'id': 'cash',
        'currency': 'EUR',
        'opening_minor': 30000,
        'include_in_budget': true,
      });
      final now = DateTime.utc(2028, 2, 20);
      const loan = 'loan';
      await ledger.saveDebt(
        Debt(
          id: loan,
          name: 'Test loan',
          type: DebtType.bank,
          counterparty: '',
          accountId: 'cash',
          currency: 'EUR',
          originalMinor: 12000,
          outstandingMinor: 12000,
          due: DateTime.utc(2028, 2, 29),
          duePrincipalMinor: 2000,
          dueCostsMinor: 500,
        ),
        recordFunding: true,
        now: now,
      );
      await ledger.saveDebt(
        Debt(
          id: 'lent',
          name: 'Test money lent',
          type: DebtType.lent,
          counterparty: '',
          accountId: 'cash',
          currency: 'EUR',
          originalMinor: 4000,
          outstandingMinor: 4000,
          due: DateTime.utc(2028, 2, 22),
          duePrincipalMinor: 4000,
        ),
        recordFunding: true,
        now: now,
      );
      final before = (await ledger.read())!;
      expect(before.accounts.single['balance_minor'], 38000);
      final loanDebt = before.debts.first;
      final lentDebt = before.debts.last;
      expect(
        monthBudget(
          accounts: before.accounts,
          payments: [],
          debts: before.debts,
          today: now,
        )['EUR']!.reserved,
        BigInt.from(2500),
      );

      final repayment = await Future.wait([
        for (var attempt = 0; attempt < 2; attempt++)
          ledger
              .settleDebt(
                loanDebt,
                principalMinor: 1500,
                interestMinor: 250,
                feeMinor: 50,
                now: now,
              )
              .then<Object?>((_) => null, onError: (Object error) => error),
      ]);
      expect(repayment.whereType<LedgerInvalid>(), [LedgerInvalid.debt]);
      await ledger.settleDebt(
        lentDebt,
        principalMinor: 4000,
        interestMinor: 0,
        feeMinor: 0,
        now: now,
      );
      await expectLater(
        ledger.settleDebt(
          (await ledger.read())!.debts.first,
          principalMinor: 10501,
          interestMinor: 0,
          feeMinor: 0,
        ),
        throwsA(LedgerInvalid.debt),
      );

      await journal.close();
      final reopened = open();
      addTearDown(reopened.close);
      final after = (await LocalLedger(() async => reopened).read())!;
      expect(after.accounts.single['balance_minor'], 40200);
      expect(after.debts.first.outstandingMinor, 10500);
      expect(after.debts.last.isSettled, isTrue);
      expect(after.debts.last.due, isNull);
      expect(after.operations, hasLength(5));
      expect(after.operations.map((entry) => entry['kind']).toSet(), {
        'debt_in',
        'debt_out',
        'debt_cost_out',
      });
      final costs = after.operations.singleWhere(
        (entry) => entry['kind'] == 'debt_cost_out',
      );
      expect(costs['interest_minor'], 250);
      expect(costs['fee_minor'], 50);
      expect(
        monthBudget(
          accounts: after.accounts,
          payments: [],
          debts: after.debts,
          today: now,
        )['EUR']!.reserved,
        BigInt.from(700),
      );
    },
  );

  test('older ledger snapshots without debts remain readable', () {
    final original = <String, dynamic>{
      'accounts': <JournalEntry>[],
      'operations': <JournalEntry>[],
      'synced_at': '2028-02-20T00:00:00.000Z',
    };
    final ledger = LedgerSnapshot.fromJson(original);
    expect(ledger.debts, isEmpty);
    expect(ledger.toJson(), original);
  });
}
