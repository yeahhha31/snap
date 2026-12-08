import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_client.dart';
import 'device_sync.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'membership.dart';
import 'offline_journal.dart';
import 'onboarding.dart';
import 'shell.dart';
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

  @override
  void initState() {
    super.initState();
    final auth = widget.auth;
    final ledger = widget.ledger;
    if (auth != null && ledger != null) _deviceSync = DeviceSync(ledger, auth);
    if (auth != null) _membership = MembershipAccess(auth);
    ledger?.bindPlusAccess(() => _membership?.plus == true);
  }

  @override
  void dispose() {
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
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: r'$nap',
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
            onThemeChanged: _changeTheme,
            onLanguageChanged: _changeLanguage,
          )
        : WelcomeScreen(onComplete: _completeWelcome),
  );
}
