import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'device ledger persists atomic, idempotent transfers and exchanges',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-local-');
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      OfflineJournal open() => OfflineJournal.open(
        '${directory.path}/snap.db',
        key,
        factory: databaseFactoryFfi,
      );
      final journal = open();
      final ledger = LocalLedger(() async => journal);
      expect(await ledger.read(), isNull);
      await Future.wait([
        ledger.createAccount({
          'id': 'cash',
          'currency': 'EUR',
          'opening_minor': 875,
        }),
        ledger.createAccount({
          'id': 'goal',
          'currency': 'EUR',
          'opening_minor': 0,
        }),
        ledger.createAccount({
          'id': 'card',
          'currency': 'USD',
          'opening_minor': 0,
        }),
      ]);

      final transfer = {
        'client_id': 'transfer',
        'kind': 'transfer',
        'account_id': 'cash',
        'destination_id': 'goal',
        'amount_minor': 125,
      };
      final exchange = {
        'client_id': 'exchange',
        'kind': 'exchange',
        'account_id': 'cash',
        'destination_id': 'card',
        'amount_minor': 300,
        'destination_amount_minor': 311,
      };
      await Future.wait([
        ledger.record(transfer),
        ledger.record(exchange),
        ledger.record(transfer),
        ledger.record({
          'client_id': 'income',
          'kind': 'income',
          'account_id': 'cash',
          'amount_minor': 125,
        }),
        ledger.record({
          'client_id': 'expense',
          'kind': 'expense',
          'account_id': 'cash',
          'amount_minor': 75,
        }),
      ]);
      await expectLater(
        ledger.record({...transfer, 'amount_minor': 126}),
        throwsA(LedgerInvalid.operation),
      );
      await expectLater(
        ledger.record({
          ...exchange,
          'client_id': 'invalid',
          'destination_id': 'goal',
        }),
        throwsA(LedgerInvalid.account),
      );
      await ledger.updateAccount('goal', {
        'archived': true,
        'goal_model': 'porsche-911-gt3-rs',
      });
      await expectLater(
        ledger.record({...transfer, 'client_id': 'archived'}),
        throwsA(LedgerInvalid.account),
      );

      final originalExpense = {
        'client_id': 'expense',
        'kind': 'expense',
        'account_id': 'cash',
        'amount_minor': 75,
      };
      await ledger.categorize('expense', 'groceries');
      await ledger.categorize('expense', 'dining');
      await ledger.record(originalExpense);
      await expectLater(
        ledger.categorize('expense', 'salary'),
        throwsA(LedgerInvalid.operation),
      );

      await journal.close();
      final reopened = open();
      addTearDown(reopened.close);
      final snapshot = await LocalLedger(() async => reopened).read();
      expect(snapshot!.operations, hasLength(4));
      expect(
        snapshot.operations.singleWhere(
          (row) => row['client_id'] == 'expense',
        )['category'],
        'dining',
      );
      expect(
        {for (final row in snapshot.accounts) row['id']: row['balance_minor']},
        {'cash': 500, 'goal': 125, 'card': 311},
      );
      expect(
        snapshot.accounts.singleWhere((row) => row['id'] == 'goal')['archived'],
        true,
      );
      expect(
        snapshot.accounts.singleWhere(
          (row) => row['id'] == 'goal',
        )['goal_model'],
        'porsche-911-gt3-rs',
      );
      expect(await reopened.snapshot('another-scope'), isNull);
    },
  );
}
