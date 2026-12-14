import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_client.dart';
import 'device_sync.dart';
import 'daily_budget.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'keyboard_dismiss.dart';
import 'membership.dart';
import 'offline_journal.dart';
import 'onboarding.dart';
import 'shell.dart';
import 'snap_reminders.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  runApp(
    SnapApp(
      preferences: preferences,
      auth: AuthClient.fromEnvironment(),
      ledger: LocalLedger(OfflineJournal.openOnDevice, enforceFreeTier: true),
    ),
  );
}

class SnapApp extends StatefulWidget {
  const SnapApp({super.key, required this.preferences, this.auth, this.ledger});

  final SharedPreferences preferences;
  final AuthClient? auth;
  final LocalLedger? ledger;

  @override
  State<SnapApp> createState() => _SnapAppState();
}

class _SnapAppState extends State<SnapApp> {
  late final SharedPreferences _preferences = widget.preferences;
  DeviceSync? _deviceSync;
  MembershipAccess? _membership;
  SnapReminders? _reminders;
  AppLifecycleListener? _reminderLifecycle;
  AppLifecycleListener? _automationLifecycle;
  Timer? _automationTimer;
  bool _checkingAutomation = false;

  @override
  void initState() {
    super.initState();
    final auth = widget.auth;
    final ledger = widget.ledger;
    if (auth != null) _membership = MembershipAccess(auth);
    if (ledger != null && SnapReminders.supported) {
      _reminders = SnapReminders(ledger, _preferences, membership: _membership);
      _reminders!.setLocale(_language.isEmpty ? null : Locale(_language));
      _reminderLifecycle = AppLifecycleListener(
        onResume: _reminders!.queueRefresh,
      );
    }
    if (auth != null && ledger != null) _deviceSync = DeviceSync(ledger, auth);
    ledger?.bindPlusAccess(
      () => developerFullAccess || _membership?.plus == true,
    );
    if (ledger != null && (_membership != null || developerFullAccess)) {
      _automationLifecycle = AppLifecycleListener(onResume: _checkAutomation);
      _membership?.addListener(_checkAutomation);
      _automationTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => _checkAutomation(),
      );
    }
  }

  Future<void> _checkAutomation() async {
    if (_checkingAutomation ||
        (!developerFullAccess && _membership?.plus != true) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _checkingAutomation = true;
    try {
      final now = DateTime.now();
      await widget.ledger!.recordDueIncome(now);
      await widget.ledger!.recordDuePayments(now);
      await widget.ledger!.runGoalAutomation(now);
    } on Exception {
      // The due entry stays available for manual confirmation or a retry.
    } finally {
      _checkingAutomation = false;
    }
  }

  @override
  void dispose() {
    _reminderLifecycle?.dispose();
    _reminders?.dispose();
    _automationLifecycle?.dispose();
    _automationTimer?.cancel();
    _membership?.removeListener(_checkAutomation);
    _deviceSync?.dispose();
    _membership?.dispose();
    super.dispose();
  }

  late bool _welcomed = _preferences.getBool('welcomed') ?? false;
  late ThemeMode _themeMode = switch (_preferences.getString('appearance')) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
  late String _language = _readLanguage();
  late bool _showCompanionAmounts =
      _preferences.getBool('snap_companion_show_amounts') ?? false;

  void _changeCompanionAmounts(bool value) {
    setState(() => _showCompanionAmounts = value);
    _preferences.setBool('snap_companion_show_amounts', value);
  }

  late DailyBudgetSettings _dailyBudget = _readDailyBudget();

  DailyBudgetSettings _readDailyBudget() {
    final stored = _preferences.getString('daily_budget');
    if (stored != null) {
      try {
        return DailyBudgetSettings.fromJson(
          jsonDecode(stored) as Map<String, dynamic>,
        );
      } on FormatException {
        return const DailyBudgetSettings();
      } on ArgumentError {
        return const DailyBudgetSettings();
      } on TypeError {
        return const DailyBudgetSettings();
      }
    }
    return const DailyBudgetSettings();
  }

  void _changeDailyBudget(DailyBudgetSettings settings) {
    setState(() => _dailyBudget = settings);
    _preferences.setString('daily_budget', jsonEncode(settings.toJson()));
  }

  String _readLanguage() {
    final language = _preferences.getString('language') ?? '';
    final supported = AppLocalizations.supportedLocales.any(
      (locale) => locale.languageCode == language,
    );
    return supported ? language : '';
  }

  void _completeWelcome() {
    setState(() => _welcomed = true);
    _preferences.setBool('welcomed', true);
  }

  void _changeTheme(ThemeMode mode) {
    setState(() => _themeMode = mode);
    _preferences.setString('appearance', mode.name);
  }

  void _changeLanguage(String language) {
    setState(() => _language = language);
    _preferences.setString('language', language);
    _reminders?.setLocale(language.isEmpty ? null : Locale(language));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: r'$nap',
    builder: (context, child) => KeyboardDismiss(child: child!),
    debugShowCheckedModeBanner: false,
    theme: snapTheme(Brightness.light),
    darkTheme: snapTheme(Brightness.dark),
    themeMode: _themeMode,
    locale: _language.isEmpty ? null : Locale(_language),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: _welcomed
        ? SnapShell(
            auth: widget.auth,
            deviceSync: _deviceSync,
            membership: _membership,
            ledger: widget.ledger,
            themeMode: _themeMode,
            language: _language,
            dailyBudget: _dailyBudget,
            reminders: _reminders,
            showCompanionAmounts: _showCompanionAmounts,
            onCompanionAmountsChanged: _changeCompanionAmounts,
            onDailyBudgetChanged: _changeDailyBudget,
            onThemeChanged: _changeTheme,
            onLanguageChanged: _changeLanguage,
          )
        : WelcomeScreen(onComplete: _completeWelcome),
  );
}
