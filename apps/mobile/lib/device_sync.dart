import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'auth_client.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';

enum CloudSyncStatus {
  disabled,
  syncing,
  synced,
  pending,
  conflict,
  failed,
  signIn,
}

enum SyncResolution { local, cloud }

enum OperationSyncStatus { local, synced, pending }

typedef SyncConflict = ({
  int cloudRevision,
  String? localFingerprint,
  DateTime? localDate,
  DateTime? cloudDate,
  int localOperations,
  int cloudOperations,
});

Object? _orderedJson(Object? value) => switch (value) {
  final Map<String, dynamic> map => {
    for (final key in (map.keys.toList()..sort())) key: _orderedJson(map[key]),
  },
  final List<dynamic> list => list.map(_orderedJson).toList(),
  _ => value,
};

String? _snapshotContents(LedgerSnapshot? snapshot) {
  if (snapshot == null) return null;
  final content = snapshot.toJson()..remove('synced_at');
  return jsonEncode(_orderedJson(content));
}

JournalEntry _cloudSnapshot(LedgerSnapshot snapshot, LedgerSnapshot? remote) =>
    {
      if (remote?.incomeSources.isNotEmpty == true) 'income_sources': const [],
      ...snapshot.toJson(),
    };

Future<String?> snapshotFingerprint(LedgerSnapshot? snapshot) async {
  final content = _snapshotContents(snapshot);
  if (content == null) return null;
  return (await Sha256().hash(utf8.encode(content))).toString();
}

Future<String> _operationFingerprint(JournalEntry entry) async =>
    (await Sha256().hash(utf8.encode(jsonEncode(_orderedJson(entry)))))
        .toString();

class DeviceSync extends ChangeNotifier {
  DeviceSync(this.ledger, this.auth) {
    ledger.addListener(_schedule);
    _periodic = Timer.periodic(const Duration(seconds: 30), (_) => sync());
    ready = sync();
  }

  final LocalLedger ledger;
  final AuthClient auth;
  late final Future<void> ready;
  late final Timer _periodic;
  Timer? _queued;
  bool _disposed = false;
  bool _busy = false;
  bool enabled = false;
  int pending = 0;
  bool hasRecovery = false;
  DateTime? lastSuccess;
  CloudSyncStatus status = CloudSyncStatus.disabled;
  SyncConflict? conflict;

  Future<OperationSyncStatus> operationStatus(JournalEntry entry) async {
    final state = await ledger.readDeviceSyncState();
    if (state?['enabled'] != true) return OperationSyncStatus.local;
    final hashes = state?['operation_fingerprints'] as Map<String, dynamic>?;
    final saved = hashes?[entry['client_id']];
    if (saved != null && saved == await _operationFingerprint(entry)) {
      return OperationSyncStatus.synced;
    }
    return OperationSyncStatus.pending;
  }

  void _schedule() {
    _queued?.cancel();
    _queued = Timer(const Duration(seconds: 2), () => sync());
  }

  @override
  void dispose() {
    _disposed = true;
    ledger.removeListener(_schedule);
    _periodic.cancel();
    _queued?.cancel();
    super.dispose();
  }

  void _refresh(CloudSyncStatus value) {
    status = value;
    if (!_disposed) notifyListeners();
  }

  Future<void> sync({
    bool enable = false,
    bool pause = false,
    SyncResolution? resolution,
  }) async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final state = await ledger.readDeviceSyncState() ?? {};
      final binding = state['owner'] as String?;
      final owner = await auth.rememberedOwner();
      enabled = state['enabled'] == true;
      lastSuccess = DateTime.tryParse(state['last_success'] as String? ?? '');
      hasRecovery = await ledger.recoverySnapshot() != null;
      if (pause) {
        enabled = false;
        conflict = null;
        await ledger.saveDeviceSyncState({...state, 'enabled': false});
        _refresh(CloudSyncStatus.disabled);
        return;
      }
      if (!enabled && !enable) {
        _refresh(CloudSyncStatus.disabled);
        return;
      }
      if (owner == null || (binding != null && binding != owner)) {
        _refresh(CloudSyncStatus.signIn);
        return;
      }

      if (enable && !enabled) {
        await ledger.saveDeviceSyncState({
          ...state,
          'owner': owner,
          'enabled': true,
        });
        enabled = true;
      }
      _refresh(CloudSyncStatus.syncing);
      final local = await ledger.read();
      final localFingerprint = await snapshotFingerprint(local);
      final baseFingerprint = state['fingerprint'];
      final baseRevision = state['revision'] as int? ?? 0;
      final localChanged = localFingerprint != baseFingerprint;
      pending = localChanged ? 1 : 0;
      final remoteData = await auth.deviceSync(owner);
      final revision = remoteData['revision'] as int;
      final json = remoteData['snapshot'] as JournalEntry?;
      final remote = json == null ? null : LedgerSnapshot.fromJson(json);
      final remoteFingerprint = await snapshotFingerprint(remote);
      final remoteChanged = revision != baseRevision;
      final same = remoteFingerprint == localFingerprint;
      Future<JournalEntry> accepted(
        int rev,
        String? fingerprint,
        LedgerSnapshot? confirmed,
      ) async {
        final saved = state['operation_fingerprints'];
        final hashes =
            fingerprint == baseFingerprint && saved is Map<String, dynamic>
            ? saved
            : {
                for (final entry
                    in confirmed?.operations ?? const <JournalEntry>[])
                  if (entry['client_id'] case final String id)
                    id: await _operationFingerprint(entry),
              };
        return {
          'owner': owner,
          'enabled': true,
          'revision': rev,
          'fingerprint': fingerprint,
          'operation_fingerprints': hashes,
          'merge_base': confirmed?.toJson(),
          'last_success': DateTime.now().toUtc().toIso8601String(),
        };
      }

      final existingConflict = conflict;
      if (!same &&
          localChanged &&
          remoteChanged &&
          (resolution == null ||
              existingConflict?.cloudRevision != revision ||
              existingConflict?.localFingerprint != localFingerprint)) {
        if (resolution == null && local != null && remote != null) {
          final storedBase = state['merge_base'];
          final base = switch (storedBase) {
            final JournalEntry snapshot => LedgerSnapshot.fromJson(snapshot),
            null when state['revision'] == 0 && baseFingerprint == null =>
              LedgerSnapshot(
                accounts: [],
                operations: [],
                syncedAt: DateTime.utc(1970),
              ),
            _ => null,
          };
          if (base != null &&
              (baseRevision == 0 ||
                  await snapshotFingerprint(base) == baseFingerprint)) {
            final merged = ledger.mergeSnapshots(base, local, remote);
            if (merged != null) {
              final metadata = await accepted(
                revision,
                remoteFingerprint,
                remote,
              );
              if (owner != await auth.rememberedOwner() || _disposed) return;
              final expected = _snapshotContents(local);
              final applied = await ledger.restoreCloudSnapshot(
                merged,
                metadata,
                (current) => _snapshotContents(current) == expected,
              );
              if (applied) {
                hasRecovery = true;
                conflict = null;
                if (owner == await auth.rememberedOwner() && !_disposed) {
                  final result = await auth.deviceSync(
                    owner,
                    baseRevision: revision,
                    snapshot: _cloudSnapshot(merged, remote),
                  );
                  await ledger.saveDeviceSyncState(
                    await accepted(
                      result['revision'] as int,
                      await snapshotFingerprint(merged),
                      merged,
                    ),
                  );
                  await _finishSync();
                  return;
                }
              }
              _refresh(CloudSyncStatus.pending);
              _schedule();
              return;
            }
          }
        }
        conflict = (
          cloudRevision: revision,
          localFingerprint: localFingerprint,
          localDate: local?.syncedAt,
          cloudDate: remote?.syncedAt,
          localOperations: local?.operations.length ?? 0,
          cloudOperations: remote?.operations.length ?? 0,
        );
        _refresh(CloudSyncStatus.conflict);
        return;
      }

      if (!same &&
          (resolution == SyncResolution.cloud || !localChanged) &&
          remote != null) {
        // Compare again under the journal transaction, so an input saved
        // during the download cannot be overwritten by the fetched snapshot.
        final expected = _snapshotContents(local);
        final metadata = await accepted(revision, remoteFingerprint, remote);
        if (owner != await auth.rememberedOwner() || _disposed) return;
        final applied = await ledger.restoreCloudSnapshot(
          remote,
          metadata,
          (current) => _snapshotContents(current) == expected,
        );
        if (!applied) {
          _refresh(CloudSyncStatus.pending);
          _schedule();
          return;
        }
        hasRecovery = local != null || hasRecovery;
      } else if (!same && local != null && localChanged) {
        if (owner != await auth.rememberedOwner() || _disposed) return;
        final result = await auth.deviceSync(
          owner,
          baseRevision: revision,
          snapshot: _cloudSnapshot(local, remote),
        );
        await ledger.saveDeviceSyncState(
          await accepted(result['revision'] as int, localFingerprint, local),
        );
      } else {
        await ledger.saveDeviceSyncState(
          await accepted(revision, localFingerprint, local),
        );
      }

      await _finishSync();
    } on AuthFailure catch (error) {
      _refresh(switch (error.status) {
        401 || 403 => CloudSyncStatus.signIn,
        409 => CloudSyncStatus.pending,
        _ => CloudSyncStatus.failed,
      });
      if (error.status == 409) _schedule();
    } catch (_) {
      _refresh(CloudSyncStatus.failed);
    } finally {
      _busy = false;
    }
  }

  Future<void> _finishSync() async {
    enabled = true;
    lastSuccess = DateTime.now();
    conflict = null;
    pending =
        await snapshotFingerprint(await ledger.read()) ==
            (await ledger.readDeviceSyncState())?['fingerprint']
        ? 0
        : 1;
    _refresh(pending == 0 ? CloudSyncStatus.synced : CloudSyncStatus.pending);
    if (pending != 0) _schedule();
  }

  Future<void> recover() async {
    if (_busy) return;
    _busy = true;
    try {
      final state = await ledger.readDeviceSyncState() ?? {};
      final previous = await ledger.recoverySnapshot();
      final expected = _snapshotContents(await ledger.read());
      if (previous != null) {
        final applied = await ledger.restoreCloudSnapshot(
          previous,
          state,
          (current) => _snapshotContents(current) == expected,
        );
        if (applied) _refresh(CloudSyncStatus.pending);
      }
    } on Exception {
      _refresh(CloudSyncStatus.failed);
    } finally {
      _busy = false;
    }
  }
}
