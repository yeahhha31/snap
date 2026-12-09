import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import 'debt.dart';
import 'income_source.dart';
import 'planned_payment.dart';

typedef JournalEntry = Map<String, dynamic>;

class LedgerSnapshot {
  LedgerSnapshot({
    required this.accounts,
    required this.operations,
    required this.syncedAt,
    this.payments = const [],
    this.debts = const [],
    this.incomeSources = const [],
  });

  factory LedgerSnapshot.fromJson(JournalEntry json) => LedgerSnapshot(
    accounts: (json['accounts'] as List).cast<JournalEntry>(),
    operations: (json['operations'] as List).cast<JournalEntry>(),
    syncedAt: DateTime.parse(json['synced_at'] as String),
    payments: (json['payments'] as List? ?? [])
        .cast<JournalEntry>()
        .map(PlannedPayment.fromJson)
        .toList(),
    incomeSources: (json['income_sources'] as List? ?? [])
        .cast<JournalEntry>()
        .map(IncomeSource.fromJson)
        .toList(),
    debts: (json['debts'] as List? ?? [])
        .cast<JournalEntry>()
        .map(Debt.fromJson)
        .toList(),
  );

  final List<JournalEntry> accounts;
  final List<JournalEntry> operations;
  final DateTime syncedAt;
  final List<PlannedPayment> payments;
  final List<Debt> debts;
  final List<IncomeSource> incomeSources;

  LedgerSnapshot updated({
    List<JournalEntry>? accounts,
    List<JournalEntry>? operations,
    List<PlannedPayment>? payments,
    List<Debt>? debts,
    List<IncomeSource>? incomeSources,
  }) => LedgerSnapshot(
    accounts: accounts ?? this.accounts,
    operations: operations ?? this.operations,
    payments: payments ?? this.payments,
    debts: debts ?? this.debts,
    incomeSources: incomeSources ?? this.incomeSources,
    syncedAt: DateTime.now(),
  );

  JournalEntry toJson() => {
    'accounts': accounts,
    'operations': operations,
    if (payments.isNotEmpty)
      'payments': payments.map((payment) => payment.toJson()).toList(),
    if (debts.isNotEmpty) 'debts': debts.map((debt) => debt.toJson()).toList(),
    if (incomeSources.isNotEmpty)
      'income_sources': incomeSources.map((source) => source.toJson()).toList(),
    'synced_at': syncedAt.toUtc().toIso8601String(),
  };
}

class OfflineJournal {
  OfflineJournal.open(String path, SecretKey key, {DatabaseFactory? factory})
    : _key = key,
      _database = (factory ?? databaseFactory).openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE snapshot (scope TEXT PRIMARY KEY, encrypted BLOB NOT NULL)
            ''');
            await db.execute('''
              CREATE TABLE pending (
                position INTEGER PRIMARY KEY AUTOINCREMENT,
                scope TEXT NOT NULL, id TEXT NOT NULL, encrypted BLOB NOT NULL,
                UNIQUE (scope, id)
              )
            ''');
          },
        ),
      );

  static final _cipher = AesGcm.with256bits();
  static const _deviceScope = 'device-ledger-v1';
  static const _storageKey = 'snap.offline.encryption-v1';
  final SecretKey _key;
  final Future<Database> _database;

  static Future<OfflineJournal>? _deviceJournal;

  static Future<OfflineJournal> openOnDevice() =>
      _deviceJournal ??= _openOnDevice();

  static Future<OfflineJournal> _openOnDevice() async {
    const storage = FlutterSecureStorage();
    final saved = await storage.read(key: _storageKey);
    final SecretKey key;
    if (saved != null) {
      key = SecretKey(base64Decode(saved));
    } else {
      key = await _cipher.newSecretKey();
      await storage.write(
        key: _storageKey,
        value: base64Encode(await key.extractBytes()),
      );
    }
    return OfflineJournal.open(
      '${await getDatabasesPath()}/snap-offline.db',
      key,
    );
  }

  List<int> _associatedData(String scope, String id) =>
      utf8.encode(jsonEncode([scope, id]));

  Future<Uint8List> _seal(String scope, String id, JournalEntry entry) async =>
      (await _cipher.encrypt(
        utf8.encode(jsonEncode(entry)),
        secretKey: _key,
        aad: _associatedData(scope, id),
      )).concatenation();

  Future<JournalEntry> _open(String scope, String id, Object? bytes) async {
    final box = SecretBox.fromConcatenation(
      bytes as Uint8List,
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final clear = await _cipher.decrypt(
      box,
      secretKey: _key,
      aad: _associatedData(scope, id),
    );
    return jsonDecode(utf8.decode(clear)) as JournalEntry;
  }

  Future<void> cache(
    String scope,
    LedgerSnapshot snapshot, {
    List<String> acknowledged = const [],
  }) async {
    final encrypted = await _seal(scope, 'snapshot', snapshot.toJson());
    await (await _database).transaction((transaction) async {
      await transaction.insert('snapshot', {
        'scope': scope,
        'encrypted': encrypted,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final id in acknowledged) {
        await transaction.delete(
          'pending',
          where: 'scope = ? AND id = ?',
          whereArgs: [scope, id],
        );
      }
    });
  }

  Future<LedgerSnapshot?> snapshot(String scope) async =>
      _readSnapshot(await _database, scope);

  Future<LedgerSnapshot?> _readSnapshot(
    DatabaseExecutor database,
    String scope,
  ) async {
    final rows = await database.query(
      'snapshot',
      where: 'scope = ?',
      whereArgs: [scope],
    );
    if (rows.isEmpty) return null;
    return LedgerSnapshot.fromJson(
      await _open(scope, 'snapshot', rows.single['encrypted']),
    );
  }

  Future<void> updateDeviceLedger(
    LedgerSnapshot Function(LedgerSnapshot?) update,
  ) async {
    // Cloud scopes include the API origin and the server profile identifier.
    const scope = _deviceScope;
    await (await _database).transaction((transaction) async {
      final current = await _readSnapshot(transaction, scope);
      final next = update(current);
      if (identical(current, next)) return;
      final encrypted = await _seal(scope, 'snapshot', next.toJson());
      await transaction.insert('snapshot', {
        'scope': scope,
        'encrypted': encrypted,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<LedgerSnapshot?> deviceLedger() => snapshot(_deviceScope);

  static const _syncScope = 'device-sync-v1';
  static const _recoveryScope = 'device-sync-recovery-v1';

  Future<JournalEntry?> deviceSyncState() async {
    final database = await _database;
    final rows = await database.query(
      'snapshot',
      where: 'scope = ?',
      whereArgs: [_syncScope],
    );
    return rows.isEmpty
        ? null
        : _open(_syncScope, 'snapshot', rows.single['encrypted']);
  }

  Future<void> saveDeviceSyncState(JournalEntry metadata) async {
    final database = await _database;
    final encrypted = await _seal(_syncScope, 'snapshot', metadata);
    await database.insert('snapshot', {
      'scope': _syncScope,
      'encrypted': encrypted,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> restoreDeviceSync(
    LedgerSnapshot remote,
    JournalEntry metadata,
    bool Function(LedgerSnapshot?) isExpected,
  ) async {
    final database = await _database;
    return database.transaction((transaction) async {
      final current = await _readSnapshot(transaction, _deviceScope);
      if (!isExpected(current)) return false;
      final rows = <String, JournalEntry>{
        _deviceScope: remote.toJson(),
        _syncScope: metadata,
        if (current != null) _recoveryScope: current.toJson(),
      };
      for (final entry in rows.entries) {
        final encrypted = await _seal(entry.key, 'snapshot', entry.value);
        await transaction.insert('snapshot', {
          'scope': entry.key,
          'encrypted': encrypted,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return true;
    });
  }

  Future<LedgerSnapshot?> deviceRecovery() => snapshot(_recoveryScope);

  Future<void> enqueue(String scope, JournalEntry entry) async {
    final id = entry['client_id'] as String;
    final encrypted = await _seal(scope, id, entry);
    final db = await _database;
    await db.transaction((transaction) async {
      final rows = await transaction.query(
        'pending',
        where: 'scope = ? AND id = ?',
        whereArgs: [scope, id],
      );
      if (rows.isNotEmpty) {
        final previous = await _open(scope, id, rows.single['encrypted']);
        if (jsonEncode(previous) != jsonEncode(entry)) {
          throw StateError('A queued operation cannot be silently replaced');
        }
        return;
      }
      await transaction.insert('pending', {
        'scope': scope,
        'id': id,
        'encrypted': encrypted,
      });
    });
  }

  Future<List<JournalEntry>> pending(String scope) async {
    final rows = await (await _database).query(
      'pending',
      where: 'scope = ?',
      whereArgs: [scope],
      orderBy: 'position',
    );
    return Future.wait([
      for (final row in rows)
        _open(scope, row['id'] as String, row['encrypted']),
    ]);
  }

  Future<void> close() async => (await _database).close();
}
