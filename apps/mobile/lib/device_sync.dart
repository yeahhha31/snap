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

Future<String?> snapshotFingerprint(LedgerSnapshot? snapshot) async {
  final content = _snapshotContents(snapshot);
  if (content == null) return null;
  return (await Sha256().hash(utf8.encode(content))).toString();
}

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
      final existingConflict = conflict;
      if (!same &&
          localChanged &&
          remoteChanged &&
          (resolution == null ||
              existingConflict?.cloudRevision != revision ||
              existingConflict?.localFingerprint != localFingerprint)) {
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

      JournalEntry accepted(int rev, String? fingerprint) => {
        'owner': owner,
        'enabled': true,
        'revision': rev,
        'fingerprint': fingerprint,
        'last_success': DateTime.now().toUtc().toIso8601String(),
      };

      if (!same &&
          (resolution == SyncResolution.cloud || !localChanged) &&
          remote != null) {
        // Compare again under the journal transaction, so an input saved
        // during the download cannot be overwritten by the fetched snapshot.
        final expected = _snapshotContents(local);
        if (owner != await auth.rememberedOwner() || _disposed) return;
        final applied = await ledger.restoreCloudSnapshot(
          remote,
          accepted(revision, remoteFingerprint),
          (current) => _snapshotContents(current) == expected,
        );
        if (!applied) {
          _refresh(CloudSyncStatus.pending);
          _schedule();
          return;
        }
        hasRecovery = local != null || hasRecovery;
      } else if (!same && local != null && localChanged) {
        final result = await auth.deviceSync(
          owner,
          baseRevision: revision,
          snapshot: local.toJson(),
        );
        await ledger.saveDeviceSyncState(
          accepted(result['revision'] as int, localFingerprint),
        );
      } else {
        await ledger.saveDeviceSyncState(accepted(revision, localFingerprint));
      }

      enabled = true;
      lastSuccess = DateTime.now();
      conflict = null;
      pending =
          await snapshotFingerprint(await ledger.read()) ==
              (await ledger.readDeviceSyncState())?['fingerprint']
          ? 0
          : 1;
      _refresh(pending == 0 ? CloudSyncStatus.synced : CloudSyncStatus.pending);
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
