import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/device_sync.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/planned_payment.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Cloud extends AuthClient {
  _Cloud() : super(Uri.parse('https://snap.example.test'));
  String? owner = 'https://snap.example.test/user-a';
  int revision = 0;
  JournalEntry? remote;
  bool offline = false;
  bool rejectNextUpload = false;

  @override
  Future<String?> rememberedOwner() async => owner;

  @override
  Future<JournalEntry> deviceSync(
    String owner, {
    JournalEntry? snapshot,
    int? baseRevision,
  }) async {
    if (offline) throw const SocketException('Offline');
    if (owner != this.owner) throw const AuthFailure(403);
    if (snapshot != null) {
      if (rejectNextUpload) {
        rejectNextUpload = false;
        throw const AuthFailure(409);
      }
      if (baseRevision != revision) throw const AuthFailure(409);
      revision++;
      remote = snapshot;
    }
    return {'revision': revision, 'snapshot': remote};
  }
}

void main() {
  test(
    'sync retries offline work, detects divergence and keeps a recovery copy',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-sync-');
      addTearDown(() => directory.delete(recursive: true));
      final key = await AesGcm.with256bits().newSecretKey();
      OfflineJournal open(String device) => OfflineJournal.open(
        '${directory.path}/$device.db',
        key,
        factory: databaseFactoryFfi,
      );
      final a = open('a');
      final b = open('b');
      addTearDown(a.close);
      addTearDown(b.close);
      final firstLedger = LocalLedger(() async => a);
      final secondLedger = LocalLedger(() async => b);
      final cloud = _Cloud();
      final first = DeviceSync(firstLedger, cloud);
      final second = DeviceSync(secondLedger, cloud);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await Future.wait([first.ready, second.ready]);
      await firstLedger.createAccount({
        'id': 'cash',
        'name': 'Cash',
        'opening_minor': 5000,
        'currency': 'EUR',
      });
      await first.sync(enable: true);
      expect(cloud.revision, 1);
      await second.sync(enable: true);
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        5000,
      );

      const expense = {
        'client_id': 'a',
        'account_id': 'cash',
        'kind': 'expense',
        'amount_minor': 200,
        'occurred_at': '2028-01-15T00:00:00Z',
      };
      cloud.offline = true;
      await firstLedger.record(expense);
      expect(await first.operationStatus(expense), OperationSyncStatus.pending);
      await first.sync();
      expect(first.status, CloudSyncStatus.failed);
      expect(first.pending, 1);
      cloud.offline = false;
      await first.sync();
      expect(cloud.revision, 2);
      expect(await first.operationStatus(expense), OperationSyncStatus.synced);
      final edited = {...expense, 'amount_minor': 300};
      expect(await first.operationStatus(edited), OperationSyncStatus.pending);
      await second.sync();

      await firstLedger.editOperation(expense, edited);
      await secondLedger.editOperation(expense, {
        ...expense,
        'amount_minor': 350,
      });
      await first.sync();
      expect(cloud.revision, 3);
      await second.sync();
      expect(second.status, CloudSyncStatus.conflict);
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        4650,
      );

      await second.sync(resolution: SyncResolution.cloud);
      expect(second.status, CloudSyncStatus.synced);
      final changed = (await secondLedger.read())!.operations.single;
      expect(await second.operationStatus(changed), OperationSyncStatus.synced);
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        4700,
      );
      expect(
        (await secondLedger.recoverySnapshot())!
            .accounts
            .single['balance_minor'],
        4650,
      );
      await second.recover();
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        4650,
      );
      cloud.owner = 'https://snap.example.test/user-b';
      await second.sync();
      expect(second.status, CloudSyncStatus.signIn);
      expect(cloud.revision, 3);

      cloud.owner = 'https://snap.example.test/user-a';
      final current = (await firstLedger.read())!.operations.single;
      await firstLedger.editOperation(current, {
        ...current,
        'amount_minor': 450,
      });
      final newer = (await firstLedger.read())!.operations.single;
      expect(await first.operationStatus(newer), OperationSyncStatus.pending);
      await first.sync();
      expect(await first.operationStatus(newer), OperationSyncStatus.synced);
      await first.sync(pause: true);
      expect(await first.operationStatus(newer), OperationSyncStatus.local);
    },
  );

  test('two offline journals merge independent work and retry safely', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('snap-merge-');
    final key = await AesGcm.with256bits().newSecretKey();
    final a = OfflineJournal.open(
      '${directory.path}/a.db',
      key,
      factory: databaseFactoryFfi,
    );
    final b = OfflineJournal.open(
      '${directory.path}/b.db',
      key,
      factory: databaseFactoryFfi,
    );
    final first = LocalLedger(() async => a);
    final second = LocalLedger(() async => b);
    final cloud = _Cloud();
    final left = DeviceSync(first, cloud);
    var right = DeviceSync(second, cloud);
    addTearDown(() async {
      left.dispose();
      right.dispose();
      first.dispose();
      second.dispose();
      await a.close();
      await b.close();
      await directory.delete(recursive: true);
    });
    await Future.wait([left.ready, right.ready]);
    for (final (id, currency, opening) in [
      ('eur', 'EUR', 1000),
      ('usd', 'USD', 2000),
    ]) {
      await first.createAccount({
        'id': id,
        'name': id,
        'currency': currency,
        'opening_minor': opening,
      });
    }
    const original = {
      'client_id': 'old',
      'account_id': 'eur',
      'kind': 'expense',
      'amount_minor': 100,
      'occurred_at': '2026-12-01T10:00:00Z',
    };
    await first.record(original);
    await left.sync(enable: true);
    await right.sync(enable: true);
    expect(cloud.revision, 1);

    final debit = {...original, 'client_id': 'debit', 'amount_minor': 250};
    final transfer = {
      ...original,
      'client_id': 'fx',
      'kind': 'exchange',
      'amount_minor': 300,
      'destination_id': 'usd',
      'destination_amount_minor': 340,
    };
    await first.record(debit);
    await first.updateAccount('eur', {'name': 'Everyday'});
    await second.record(transfer);
    await second.updateAccount('eur', {'include_in_budget': false});
    await second.deleteOperation(original);
    await left.sync();
    expect(cloud.revision, 2);

    // Reopen the sync service to use the accepted base from encrypted storage.
    cloud.offline = true;
    right.dispose();
    right = DeviceSync(second, cloud);
    await right.ready;
    cloud.offline = false;
    cloud.rejectNextUpload = true;
    await right.sync();
    expect(right.status, CloudSyncStatus.pending);
    expect(cloud.revision, 2);
    expect(
      (await second.recoverySnapshot())!.operations.map(
        (row) => row['client_id'],
      ),
      ['fx'],
    );

    await right.sync();
    await left.sync();
    expect(cloud.revision, 3);
    expect(left.status, CloudSyncStatus.synced);
    expect(right.status, CloudSyncStatus.synced);
    for (final ledger in [first, second]) {
      final result = (await ledger.read())!;
      expect(
        result.operations.map((row) => row['client_id']),
        unorderedEquals(['debit', 'fx']),
      );
      expect(result.accounts.first, containsPair('name', 'Everyday'));
      expect(result.accounts.first, containsPair('include_in_budget', false));
      expect(
        {for (final row in result.accounts) row['id']: row['balance_minor']},
        {'eur': 450, 'usd': 2340},
      );
    }
    expect(await right.operationStatus(transfer), OperationSyncStatus.synced);
    await right.sync();
    expect(cloud.revision, 3);

    await first.savePayment(
      PlannedPayment(
        id: 'rent',
        name: 'Rent',
        accountId: 'eur',
        amountMinor: 100,
        due: DateTime.utc(2026, 12, 1),
        anchorDay: 1,
        period: PaymentPeriod.monthly,
      ),
    );
    await left.sync();
    await right.sync();
    final planned = (await first.read())!.payments.single;
    await first.resolvePayment(planned, PaymentAction.skip);
    await second.resolvePayment(planned, PaymentAction.confirm);
    await left.sync();
    await right.sync();
    expect(right.status, CloudSyncStatus.conflict);
    expect(
      (await second.read())!.operations.first['planned_payment_id'],
      'rent',
    );
    expect(
      (await first.read())!.operations.any(
        (row) => row['planned_payment_id'] == 'rent',
      ),
      isFalse,
    );
  });

  final endpoint = Platform.environment['SNAP_SYNC_TEST_URL'];
  test('two device journals converge through Snap Cloud HTTP', () async {
    sqfliteFfiInit();
    FlutterSecureStorage.setMockInitialValues({});
    final auth = AuthClient(Uri.parse(endpoint!));
    await auth.login(
      Platform.environment['SNAP_SYNC_TEST_EMAIL']!,
      Platform.environment['SNAP_SYNC_TEST_PASSWORD']!,
    );
    final key = await AesGcm.with256bits().newSecretKey();
    final directory = await Directory.systemTemp.createTemp('snap-http-merge-');
    OfflineJournal open(String name) => OfflineJournal.open(
      '${directory.path}/$name.db',
      key,
      factory: databaseFactoryFfi,
    );
    final a = open('first');
    final b = open('second');
    final first = LocalLedger(() async => a);
    final second = LocalLedger(() async => b);
    final left = DeviceSync(first, auth);
    final right = DeviceSync(second, auth);
    addTearDown(() async {
      left.dispose();
      right.dispose();
      first.dispose();
      second.dispose();
      await a.close();
      await b.close();
      await directory.delete(recursive: true);
    });
    await Future.wait([left.ready, right.ready]);
    await first.createAccount({
      'id': 'cash',
      'name': 'Cash',
      'currency': 'EUR',
      'opening_minor': 3000,
    });
    await left.sync(enable: true);
    await right.sync(enable: true);

    const row = {
      'kind': 'expense',
      'account_id': 'cash',
      'occurred_at': '2026-12-01T10:00:00Z',
    };
    await first.record({...row, 'client_id': 'first', 'amount_minor': 110});
    await second.record({...row, 'client_id': 'second', 'amount_minor': 390});
    await left.sync();
    await right.sync();
    await left.sync();
    expect(left.status, CloudSyncStatus.synced);
    expect(right.status, CloudSyncStatus.synced);
    for (final ledger in [first, second]) {
      final result = (await ledger.read())!;
      expect(result.accounts.single['balance_minor'], 2500);
      expect(
        result.operations.map((entry) => entry['client_id']),
        unorderedEquals(['first', 'second']),
      );
    }
    final cloud = await auth.deviceSync((await auth.rememberedOwner())!);
    expect(cloud['revision'], 3);
    await right.sync();
    expect(
      (await auth.deviceSync((await auth.rememberedOwner())!))['revision'],
      3,
    );
  }, skip: endpoint == null);
}
