import 'dart:async';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'finance_calendar.dart';
import 'goal_plan.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

enum ReminderKind { income, payments, debts, subscriptions, goals, budget }

typedef SnapReminder = ({String id, ReminderKind kind, DateTime when});

List<SnapReminder> planReminders(
  LedgerSnapshot snapshot,
  DateTime now, {
  required Set<ReminderKind> enabled,
  required int hour,
  required int minute,
}) {
  final today = calendarDay(now);
  final end = today.add(const Duration(days: 30));
  final reminders = <String, SnapReminder>{};
  void add(ReminderKind kind, DateTime day) {
    final at = DateTime(day.year, day.month, day.day, hour, minute);
    if (!enabled.contains(kind) || !at.isAfter(now) || day.isAfter(end)) return;
    final id = 'snap.${kind.name}.${day.toIso8601String()}';
    reminders[id] = (id: id, kind: kind, when: at);
  }

  final active = {
    for (final account in snapshot.accounts)
      if (account['archived'] != true) account['id'],
  };
  final incomeDays = {
    for (final income in snapshot.incomeSources)
      if (!income.archived &&
          income.remind &&
          active.contains(income.accountId))
        ?income.due,
  };
  for (final date in incomeDays) {
    add(ReminderKind.income, date);
  }
  for (final payment in snapshot.payments) {
    final days = payment.reminderDays;
    if (days == null || !active.contains(payment.accountId)) continue;
    final kind = payment.subscription == null
        ? ReminderKind.payments
        : ReminderKind.subscriptions;
    for (final due in payment.datesInRange(
      today,
      end.add(Duration(days: days)),
    )) {
      add(kind, due.subtract(Duration(days: days)));
    }
    if (payment.subscription?.trialEnds case final trial?
        when !payment.archived && !payment.paused) {
      add(ReminderKind.subscriptions, trial.subtract(Duration(days: days)));
    }
  }
  for (final event in financeCalendar(snapshot, today, end)) {
    if (event.kind == CalendarEventKind.debt) {
      add(ReminderKind.debts, event.day);
    }
    if (event.kind == CalendarEventKind.goal) {
      add(ReminderKind.goals, event.day);
    }
  }
  for (
    var day = today;
    !day.isAfter(end);
    day = day.add(const Duration(days: 1))
  ) {
    add(ReminderKind.budget, day);
  }
  final ordered = reminders.values.toList()
    ..sort((a, b) {
      final time = a.when.compareTo(b.when);
      return time != 0 ? time : a.id.compareTo(b.id);
    });
  // Leave room under iOS's pending-notification limit for other features.
  return ordered.take(60).toList();
}

class SnapReminders extends ChangeNotifier {
  SnapReminders(this.ledger, this.preferences) {
    ledger.addListener(queueRefresh);
  }

  final LocalLedger ledger;
  final SharedPreferences preferences;
  static const channel = MethodChannel('snap/platform');
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  bool get enabled => preferences.getBool('snap_reminders_enabled') ?? false;
  bool get quiet => preferences.getBool('snap_reminders_quiet') ?? false;
  int get hour => preferences.getInt('snap_reminders_hour') ?? 9;
  int get minute => preferences.getInt('snap_reminders_minute') ?? 0;
  Set<ReminderKind> get kinds {
    final saved = preferences.getStringList('snap_reminder_kinds');
    return ReminderKind.values
        .where(
          (kind) => saved?.contains(kind.name) ?? kind != ReminderKind.budget,
        )
        .toSet();
  }

  Timer? _timer;
  bool _busy = false;
  bool _again = false;
  bool _disposed = false;
  Locale? _locale;
  List<Map<String, Object>>? _last;

  void setLocale(Locale? locale) {
    _locale = locale;
    queueRefresh();
  }

  Future<bool> setEnabled(bool value) async {
    if (value) {
      try {
        if (await channel.invokeMethod<bool>('reminderPermission') != true) {
          return false;
        }
      } on PlatformException {
        return false;
      } on MissingPluginException {
        return false;
      }
    }
    await preferences.setBool('snap_reminders_enabled', value);
    _updated();
    return true;
  }

  Future<void> setKind(ReminderKind kind, bool enabled) async {
    final next = kinds;
    if (enabled) {
      next.add(kind);
    } else {
      next.remove(kind);
    }
    await preferences.setStringList(
      'snap_reminder_kinds',
      next.map((item) => item.name).toList(),
    );
    _updated();
  }

  Future<void> setQuiet(bool value) async {
    await preferences.setBool('snap_reminders_quiet', value);
    _updated();
  }

  Future<void> setTime(int hour, int minute) async {
    await preferences.setInt('snap_reminders_hour', hour);
    await preferences.setInt('snap_reminders_minute', minute);
    _updated();
  }

  void _updated() {
    if (_disposed) return;
    notifyListeners();
    queueRefresh();
  }

  void queueRefresh() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), _refresh);
  }

  Future<void> _refresh() async {
    if (!supported || _disposed) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      final rows = <Map<String, Object>>[];
      if (await ledger.read() case final snapshot?) {
        final primary = _locale ?? PlatformDispatcher.instance.locale;
        final language =
            AppLocalizations.supportedLocales
                .where((locale) => locale.languageCode == primary.languageCode)
                .firstOrNull ??
            const Locale('en');
        final text = await AppLocalizations.delegate.load(language);
        if (enabled) {
          for (final item in planReminders(
            snapshot,
            DateTime.now(),
            enabled: kinds,
            hour: hour,
            minute: minute,
          )) {
            rows.add({
              'id': item.id,
              'when': item.when.millisecondsSinceEpoch,
              'title': r'$nap',
              'body': reminderLabel(text, item.kind),
              'quiet': quiet,
            });
          }
        }
        await _checkGoalMilestones(snapshot, text);
      }
      if (_last.toString() != rows.toString() && !_disposed) {
        await channel.invokeMethod<void>('replaceReminders', rows);
        _last = rows;
      }
    } on PlatformException {
      _last = null;
    } on MissingPluginException {
      _last = null;
    } finally {
      _busy = false;
      if (_again) {
        _again = false;
        queueRefresh();
      }
    }
  }

  Future<void> _checkGoalMilestones(
    LedgerSnapshot snapshot,
    AppLocalizations text,
  ) async {
    for (final goal in snapshot.accounts) {
      final target = goal['goal_target_minor'];
      final id = goal['id'];
      if (target is! int ||
          id is! String ||
          goal['archived'] == true ||
          goal['goal_paused'] == true) {
        continue;
      }
      final key = 'snap_goal_milestone.$id';
      final reached = reachedGoalMilestone(
        goal['balance_minor'] as int,
        target,
      );
      final previous = preferences.getInt(key);
      if (previous != null && previous >= reached) continue;
      if (_disposed) return;
      if (previous != null && enabled && kinds.contains(ReminderKind.goals)) {
        final posted = await channel.invokeMethod<bool>('postGoalMilestone', {
          'id': 'goal.milestone.$id.$reached',
          'title': r'$nap',
          'body': reached == 100
              ? text.goalReachedTitle
              : text.goalMilestone(reached),
          'quiet': quiet,
        });
        if (posted != true) continue;
      }
      await preferences.setInt(key, reached);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ledger.removeListener(queueRefresh);
    _timer?.cancel();
    super.dispose();
  }
}

String reminderLabel(AppLocalizations text, ReminderKind kind) =>
    switch (kind) {
      ReminderKind.income => text.incomeAwaiting,
      ReminderKind.payments => text.paymentReminderReady,
      ReminderKind.debts => text.debtsTitle,
      ReminderKind.subscriptions => text.subscriptionsTitle,
      ReminderKind.goals => text.goalDeadline,
      ReminderKind.budget => text.dailyBudgetTitle,
    };
