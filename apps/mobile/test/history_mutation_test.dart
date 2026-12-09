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
  test('partial refunds are linked and cannot exceed the purchase', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('snap-refunds-');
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
    await ledger.createAccount({
      'id': 'card',
      'currency': 'EUR',
      'opening_minor': 1000,
    });
    final purchase = <String, dynamic>{
      'client_id': 'purchase',
      'kind': 'expense',
      'account_id': 'card',
      'amount_minor': 500,
      'occurred_at': '2026-12-01T10:00:00Z',
    };
    await ledger.record(purchase);
    await expectLater(
      ledger.categorizeMany({'purchase', 'unknown'}, 'groceries'),
      throwsA(LedgerInvalid.freeTier),
    );
    ledger.bindPlusAccess(() => true);
    await expectLater(
      ledger.categorizeMany({'purchase', 'unknown'}, 'groceries'),
      throwsA(LedgerInvalid.operation),
    );
    expect((await ledger.read())!.operations.single['category'], isNull);
    Future<void> refund(String id, int amount) => ledger.recordRefund(
      id: id,
      purchaseId: 'purchase',
      amount: amount,
      date: DateTime.utc(2026, 12, 2),
    );

    await refund('refund-a', 200);
    await refund('refund-a', 200);
    final partial = (await ledger.read())!;
    expect(partial.accounts.single['balance_minor'], 700);
    final entry = partial.operations.first;
    expect(entry['refund_of'], 'purchase');
    expect(refundableAmount(purchase, partial.operations), 300);
    await expectLater(
      refund('too-large', 301),
      throwsA(LedgerInvalid.operation),
    );
    await expectLater(
      ledger.editOperation(purchase, {...purchase, 'amount_minor': 199}),
      throwsA(LedgerInvalid.operation),
    );
    await expectLater(
      ledger.deleteOperation(purchase),
      throwsA(LedgerInvalid.operation),
    );

    await ledger.deleteOperation(entry);
    expect((await ledger.read())!.accounts.single['balance_minor'], 500);
    await ledger.restoreOperation(entry);
    await ledger.restoreOperation(entry);
    await refund('refund-b', 300);
    final full = (await ledger.read())!;
    expect(full.accounts.single['balance_minor'], 1000);
    expect(full.operations, hasLength(3));
    expect(refundableAmount(purchase, full.operations), 0);
  });
}
