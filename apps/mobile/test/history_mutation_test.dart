import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'editing, deleting and restoring an exchange applies both legs once',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-history-');
      final key = await AesGcm.with256bits().newSecretKey();
      final journal = OfflineJournal.open(
        '${directory.path}/history.db',
        key,
        factory: databaseFactoryFfi,
      );
      final ledger = LocalLedger(() async => journal);
      addTearDown(() async {
        ledger.dispose();
        await journal.close();
        await directory.delete(recursive: true);
      });
      for (final (id, currency, opening) in [
        ('eur', 'EUR', 1000),
        ('usd', 'USD', 200),
        ('cash', 'USD', 0),
      ]) {
        await ledger.createAccount({
          'id': id,
          'currency': currency,
          'opening_minor': opening,
        });
      }
      final original = <String, dynamic>{
        'client_id': 'exchange-1',
        'kind': 'exchange',
        'occurred_at': '2026-12-01T10:00:00Z',
        'account_id': 'eur',
        'destination_id': 'usd',
        'amount_minor': 300,
        'destination_amount_minor': 330,
        'name': 'Travel money',
        'tags': ['trip'],
      };
      await ledger.record(original);
      final existing = (await ledger.read())!.operations.single;

      Future<void> expectBalances(int eur, int usd, int cash) async {
        final result = (await ledger.read())!;
        expect(
          {for (final row in result.accounts) row['id']: row['balance_minor']},
          {'eur': eur, 'usd': usd, 'cash': cash},
        );
      }

      await expectBalances(700, 530, 0);
      final updated = {
        ...original,
        'destination_id': 'cash',
        'amount_minor': 500,
        'destination_amount_minor': 550,
        'tags': ['trip', 'weekend'],
      };
      await ledger.editOperation(existing, updated);
      await ledger.editOperation(existing, updated);
      await ledger.record(original);
      await expectBalances(500, 200, 550);
      await expectLater(
        ledger.editOperation(existing, {...updated, 'amount_minor': 600}),
        throwsA(LedgerInvalid.operation),
      );
      await expectBalances(500, 200, 550);

      final latest = (await ledger.read())!.operations.single;
      expect(latest['tags'], ['trip', 'weekend']);
      await ledger.updateAccount('cash', {'archived': true});
      await ledger.deleteOperation(latest);
      expect((await ledger.read())!.operations, isEmpty);
      await expectBalances(1000, 200, 0);
      await ledger.restoreOperation(latest);
      await ledger.restoreOperation(latest);
      expect(
        (await ledger.read())!.operations.single['client_id'],
        'exchange-1',
      );
      await expectBalances(500, 200, 550);

      final linked = {
        'client_id': 'payment/linked',
        'kind': 'expense',
        'account_id': 'usd',
        'amount_minor': 100,
        'occurred_at': '2026-12-01T12:00:00Z',
        'planned_payment_id': 'linked',
      };
      await ledger.record(linked);
      await expectLater(
        ledger.deleteOperation(linked),
        throwsA(LedgerInvalid.operation),
      );
      await expectLater(
        ledger.editOperation(linked, {...linked, 'amount_minor': 1}),
        throwsA(LedgerInvalid.operation),
      );
      await expectBalances(500, 100, 550);
    },
  );
}
