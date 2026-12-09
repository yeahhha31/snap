import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';
import 'snap_reminders.dart';

class SnapRemindersPage extends StatelessWidget {
  const SnapRemindersPage({super.key, required this.reminders});
  final SnapReminders reminders;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(text.systemReminders)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: reminders,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Card(
                child: SwitchListTile(
                  title: Text(text.systemReminders),
                  value: reminders.enabled,
                  onChanged: (value) async {
                    final granted = await reminders.setEnabled(value);
                    if (!granted && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(text.systemReminderPermission)),
                      );
                    }
                  },
                ),
              ),
              if (reminders.enabled) ...[
                Card(
                  child: ListTile(
                    title: Text(text.systemReminderTime),
                    subtitle: Text(
                      TimeOfDay(
                        hour: reminders.hour,
                        minute: reminders.minute,
                      ).format(context),
                    ),
                    onTap: () async {
                      final time = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(
                          hour: reminders.hour,
                          minute: reminders.minute,
                        ),
                      );
                      if (time != null) {
                        await reminders.setTime(time.hour, time.minute);
                      }
                    },
                  ),
                ),
                Card(
                  child: CheckboxListTile(
                    title: Text(text.systemReminderQuiet),
                    value: reminders.quiet,
                    onChanged: (value) => reminders.setQuiet(value ?? false),
                  ),
                ),
                Card(
                  child: Column(
                    children: [
                      for (final kind in ReminderKind.values)
                        if (!kind.business || reminders.canShowBusinessSettings)
                          CheckboxListTile(
                            title: Text(reminderLabel(text, kind)),
                            value: reminders.kinds.contains(kind),
                            onChanged: (value) =>
                                reminders.setKind(kind, value ?? false),
                          ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
