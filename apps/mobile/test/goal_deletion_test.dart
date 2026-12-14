import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('deleting a goal requires zero balance and preserves history', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('snap-goal-delete');
    addTearDown(() => directory.delete(recursive: true));
    final journal = OfflineJournal.open(
      '${directory.path}/journal.db',
      await AesGcm.with256bits().newSecretKey(),
      factory: databaseFactoryFfi,
    );
    addTearDown(journal.close);
    final ledger = LocalLedger(() async => journal);
    addTearDown(ledger.dispose);
    await ledger.createAccount({
      'id': 'cash',
      'currency': 'EUR',
      'opening_minor': 1000,
    });
    await ledger.createAccount({
      'id': 'goal',
      'currency': 'EUR',
      'opening_minor': 0,
      'goal_target_minor': 500,
    });
    final transfer = {
      'client_id': 'deposit',
      'kind': 'transfer',
      'account_id': 'cash',
      'destination_id': 'goal',
      'amount_minor': 200,
    };
    await ledger.record(transfer);
    await expectLater(
      ledger.deleteGoal('goal'),
      throwsA(LedgerInvalid.account),
    );
    await ledger.record({
      'client_id': 'return',
      'kind': 'transfer',
      'account_id': 'goal',
      'destination_id': 'cash',
      'amount_minor': 200,
    });
    await ledger.deleteGoal('goal');
    await ledger.deleteGoal('goal');
    final snapshot = (await ledger.read())!;
    expect(
      snapshot.accounts.firstWhere(
        (row) => row['id'] == 'goal',
      )['goal_deleted'],
      true,
    );
    expect(
      snapshot.accounts.firstWhere(
        (row) => row['id'] == 'cash',
      )['balance_minor'],
      1000,
    );
    expect(snapshot.operations.length, 2);
    await expectLater(
      ledger.deleteOperation(transfer),
      throwsA(LedgerInvalid.account),
    );
    await ledger.restoreGoal('goal');
    expect(
      (await ledger.read())!.accounts.firstWhere(
        (row) => row['id'] == 'goal',
      )['archived'],
      false,
    );
  });
}
