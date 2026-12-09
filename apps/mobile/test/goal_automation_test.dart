import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/goal_automation.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'goal automation protects bills, uses priority, and posts transfers once',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp(
        'snap-goal-auto-',
      );
      final key = await AesGcm.with256bits().newSecretKey();
      final journal = OfflineJournal.open(
        '${directory.path}/book.db',
        key,
        factory: databaseFactoryFfi,
      );
      addTearDown(() async {
        await journal.close();
        await directory.delete(recursive: true);
      });
      final ledger = LocalLedger(() async => journal);
      for (final (id, opening, target, priority) in [
        ('source', 2000, null, null),
        ('priority', 0, 10000, 'high'),
        ('later', 0, 10000, 'low'),
      ]) {
        await ledger.createAccount({
          'id': id,
          'name': id,
          'currency': 'EUR',
          'opening_minor': opening,
          'goal_target_minor': ?target,
          'goal_priority': ?priority,
        });
      }
      const rule = GoalAutomation(
        sourceId: 'source',
        enabled: true,
        incomeBasisPoints: 6000,
        salaryMinor: 500,
        roundUpMinor: 1000,
        protectedMinor: 2500,
      );
      await expectLater(
        ledger.saveGoalAutomation('priority', rule),
        throwsA(LedgerInvalid.freeTier),
      );
      ledger.bindPlusAccess(() => true);
      await ledger.saveGoalAutomation('later', rule);
      await ledger.saveGoalAutomation('priority', rule);
      final salary = <String, dynamic>{
        'kind': 'income',
        'category': 'salary',
        'client_id': 'salary',
        'account_id': 'source',
        'amount_minor': 3000,
        'occurred_at': DateTime(2027, 1, 25, 10).toIso8601String(),
      };
      await Future.wait([ledger.record(salary), ledger.record(salary)]);
      final first = (await ledger.read())!;
      expect(first.operations, hasLength(3));
      expect(
        {for (final row in first.accounts) row['id']: row['balance_minor']},
        {'source': 2500, 'priority': 2300, 'later': 200},
      );
      expect(
        first.operations.where((row) => row['kind'] == 'transfer'),
        hasLength(2),
      );
      await expectLater(
        ledger.deleteOperation(salary),
        throwsA(LedgerInvalid.operation),
      );

      await ledger.createAccount({
        'id': 'donor',
        'name': 'Donor',
        'currency': 'EUR',
        'opening_minor': 3000,
      });
      await ledger.record({
        'client_id': 'extra-cash',
        'kind': 'transfer',
        'account_id': 'donor',
        'destination_id': 'source',
        'amount_minor': 3000,
        'occurred_at': salary['occurred_at'],
      });
      final beforePurchase = (await ledger.read())!;
      final cash = beforePurchase.accounts.first['balance_minor'] as int;
      await ledger.record({
        ...salary,
        'client_id': 'purchase',
        'kind': 'expense',
        'category': 'groceries',
        'amount_minor': 740,
      });
      final result = (await ledger.read())!;
      final extra = result.operations.singleWhere(
        (row) => row['goal_trigger'] == 'purchase',
      );
      expect(extra['amount_minor'], 260);
      expect(result.accounts.first['balance_minor'], cash - 1000);

      await expectLater(
        ledger.markGoalReached('priority'),
        throwsA(LedgerInvalid.account),
      );
      await ledger.updateAccount('priority', {'goal_target_minor': 2000});
      await ledger.markGoalReached('priority');
      await ledger.markGoalReached('priority');
      final completed = (await ledger.read())!;
      expect(completed.operations, result.operations);
      expect(
        completed.accounts.singleWhere(
          (row) => row['id'] == 'priority',
        )['goal_reached_target_minor'],
        2000,
      );
    },
  );
}
