import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/device_sync.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Cloud extends AuthClient {
  _Cloud() : super(Uri.parse('https://snap.example.test'));
  String? owner = 'https://snap.example.test/user-a';
  int revision = 0;
  JournalEntry? remote;
  bool offline = false;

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
      await secondLedger.record({
        ...expense,
        'client_id': 'b',
        'amount_minor': 350,
      });
      cloud.offline = false;
      await first.sync();
      expect(cloud.revision, 2);
      expect(await first.operationStatus(expense), OperationSyncStatus.synced);
      final edited = {...expense, 'amount_minor': 300};
      expect(await first.operationStatus(edited), OperationSyncStatus.pending);
      await second.sync();
      expect(second.status, CloudSyncStatus.conflict);
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        4650,
      );

      await second.sync(resolution: SyncResolution.cloud);
      expect(second.status, CloudSyncStatus.synced);
      expect(await second.operationStatus(expense), OperationSyncStatus.synced);
      expect(
        (await secondLedger.read())!.accounts.single['balance_minor'],
        4800,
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
      expect(cloud.revision, 2);

      cloud.owner = 'https://snap.example.test/user-a';
      await firstLedger.editOperation(expense, edited);
      final changed = (await firstLedger.read())!.operations.single;
      expect(await first.operationStatus(changed), OperationSyncStatus.pending);
      await first.sync();
      expect(await first.operationStatus(changed), OperationSyncStatus.synced);
      await first.sync(pause: true);
      expect(await first.operationStatus(changed), OperationSyncStatus.local);
    },
  );
}
