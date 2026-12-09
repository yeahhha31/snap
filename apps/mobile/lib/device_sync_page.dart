import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_page.dart';
import 'device_sync.dart';
import 'l10n/app_localizations.dart';

class DeviceSyncPage extends StatelessWidget {
  const DeviceSyncPage({super.key, required this.sync});

  final DeviceSync sync;

  Future<void> _confirm(
    BuildContext context,
    String title,
    String details,
    Future<void> Function() action,
  ) async {
    final text = AppLocalizations.of(context)!;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(details),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.financeSave),
          ),
        ],
      ),
    );
    if (agreed == true) await action();
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMd(locale).add_jm();
    String time(DateTime? date) =>
        date == null ? '—' : dates.format(date.toLocal());

    return Scaffold(
      appBar: AppBar(title: Text(text.deviceSyncTitle)),
      body: ListenableBuilder(
        listenable: sync,
        builder: (context, _) {
          final busy = sync.status == CloudSyncStatus.syncing;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(text.deviceSyncInfo),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: Text(text.deviceSyncStatus(sync.status.name)),
                  subtitle: Text(
                    [
                      '${text.syncLast} · ${time(sync.lastSuccess)}',
                      '${text.syncPending} · ${sync.pending}',
                    ].join('\n'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (busy) const LinearProgressIndicator(),
              if (sync.conflict case final conflict?) ...[
                Text(
                  '${text.syncConflictLocal} · ${time(conflict.localDate)} · ${conflict.localOperations}',
                ),
                Text(
                  '${text.syncConflictCloud} · ${time(conflict.cloudDate)} · ${conflict.cloudOperations}',
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _confirm(
                          context,
                          text.syncKeepLocal,
                          text.syncKeepLocalInfo,
                          () => sync.sync(resolution: SyncResolution.local),
                        ),
                  child: Text(text.syncKeepLocal),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _confirm(
                          context,
                          text.syncKeepCloud,
                          text.syncKeepCloudInfo,
                          () => sync.sync(resolution: SyncResolution.cloud),
                        ),
                  child: Text(text.syncKeepCloud),
                ),
              ],
              FilledButton(
                onPressed: busy
                    ? null
                    : () => sync.enabled
                          ? sync.sync()
                          : _confirm(
                              context,
                              text.deviceSyncEnable,
                              text.deviceSyncInfo,
                              () => sync.sync(enable: true),
                            ),
                child: Text(
                  sync.enabled ? text.deviceSyncNow : text.deviceSyncEnable,
                ),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AuthPage(client: sync.auth),
                          ),
                        );
                        await sync.sync();
                      },
                child: Text(text.cloudAccount),
              ),
              if (sync.enabled)
                TextButton(
                  onPressed: busy ? null : () => sync.sync(pause: true),
                  child: Text(text.deviceSyncPause),
                ),
              if (sync.hasRecovery)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _confirm(
                          context,
                          text.syncRecover,
                          text.syncRecoverInfo,
                          sync.recover,
                        ),
                  child: Text(text.syncRecover),
                ),
            ],
          );
        },
      ),
    );
  }
}
