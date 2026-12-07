import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'encrypted operations survive reopening and stay isolated by owner',
    () async {
      sqfliteFfiInit();
      final folder = await Directory.systemTemp.createTemp('snap-journal-test');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/journal.db';
      final key = SecretKey(List.generate(32, (index) => index));
      final first = OfflineJournal.open(path, key, factory: databaseFactoryFfi);

      const one = {
        'client_id': 'first',
        'amount_minor': 123,
        'memo': 'private note',
      };
      const two = {'client_id': 'second', 'amount_minor': 500};
      await first.enqueue('owner-a', one);
      await first.enqueue('owner-a', one);
      await first.enqueue('owner-a', two);
      await first.enqueue('owner-b', {
        'client_id': 'first',
        'amount_minor': 999,
      });
      await expectLater(
        first.enqueue('owner-a', {...one, 'amount_minor': 321}),
        throwsStateError,
      );
      await first.cache(
        'owner-a',
        LedgerSnapshot(
          accounts: [
            {'name': 'private account'},
          ],
          operations: [],
          syncedAt: DateTime.utc(2026, 12, 7),
        ),
      );
      await first.close();

      final bytes = await File(path).readAsBytes();
      expect(String.fromCharCodes(bytes), isNot(contains('private note')));
      expect(String.fromCharCodes(bytes), isNot(contains('private account')));

      final reopened = OfflineJournal.open(
        path,
        key,
        factory: databaseFactoryFfi,
      );
      expect(await reopened.pending('owner-a'), [one, two]);
      expect(await reopened.snapshot('owner-b'), isNull);
      expect(
        (await reopened.snapshot('owner-a'))!.syncedAt,
        DateTime.utc(2026, 12, 7),
      );
      await reopened.cache(
        'owner-a',
        LedgerSnapshot(
          accounts: [],
          operations: [one],
          syncedAt: DateTime.utc(2026, 12, 8),
        ),
        acknowledged: ['first'],
      );
      expect(await reopened.pending('owner-a'), [two]);
      expect(await reopened.pending('owner-b'), [
        {'client_id': 'first', 'amount_minor': 999},
      ]);
      await reopened.close();

      final db = await databaseFactoryFfi.openDatabase(path);
      await db.update(
        'pending',
        {'encrypted': Uint8List(48)},
        where: 'scope = ?',
        whereArgs: ['owner-a'],
      );
      await db.close();
      final tampered = OfflineJournal.open(
        path,
        key,
        factory: databaseFactoryFfi,
      );
      await expectLater(
        tampered.pending('owner-a'),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
      await tampered.close();
    },
  );
}
