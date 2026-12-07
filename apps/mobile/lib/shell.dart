import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'auth_page.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';

class SnapShell extends StatefulWidget {
  const SnapShell({
    super.key,
    this.auth,
    required this.themeMode,
    required this.language,
    required this.onThemeChanged,
    required this.onLanguageChanged,
  });

  final AuthClient? auth;
  final ThemeMode themeMode;
  final String language;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<String> onLanguageChanged;

  @override
  State<SnapShell> createState() => _SnapShellState();
}

class _SnapShellState extends State<SnapShell> {
  static const _quickIndex = 2;
  int _destination = 0;

  void _selectDestination(int index) {
    if (index != _quickIndex) {
      setState(() => _destination = index);
      return;
    }
    if (widget.auth != null) {
      _openFinance(quickEntry: true);
      return;
    }
    final text = AppLocalizations.of(context)!;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text.quickAdd,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(text.quickDescription),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(text.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openFinance({bool quickEntry = false}) {
    final auth = widget.auth;
    if (auth == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FinancePage(client: auth, quickEntry: quickEntry),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _destination,
          children: [
            _Overview(
              heading: text.homeTitle,
              description: text.homeDescription,
              action: widget.auth == null ? null : _openFinance,
              icon: Icons.account_balance_wallet_outlined,
            ),
            _Overview(
              heading: text.historyTitle,
              description: text.historyDescription,
              action: widget.auth == null ? null : _openFinance,
              icon: Icons.receipt_long_outlined,
            ),
            const SizedBox.shrink(),
            _Overview(
              heading: text.goalsTitle,
              description: text.goalsDescription,
              icon: Icons.savings_outlined,
            ),
            _Preferences(
              auth: widget.auth,
              themeMode: widget.themeMode,
              language: widget.language,
              onThemeChanged: widget.onThemeChanged,
              onLanguageChanged: widget.onLanguageChanged,
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _destination,
        onDestinationSelected: _selectDestination,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: text.home,
          ),
          NavigationDestination(
            icon: const Icon(Icons.receipt_long_outlined),
            label: text.history,
          ),
          NavigationDestination(
            icon: const Icon(Icons.add_circle, size: 32),
            tooltip: text.quickAdd,
            label: text.quickAdd,
          ),
          NavigationDestination(
            icon: const Icon(Icons.savings_outlined),
            label: text.goals,
          ),
          NavigationDestination(
            icon: const Icon(Icons.more_horiz),
            label: text.more,
          ),
        ],
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.heading,
    required this.description,
    this.action,
    required this.icon,
  });

  final String heading;
  final String description;
  final VoidCallback? action;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Pane(
      heading: heading,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 30),
              const SizedBox(height: 18),
              Text(description, style: theme.textTheme.bodyLarge),
              if (action != null) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: action,
                  child: Text(AppLocalizations.of(context)!.financeAccounts),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Preferences extends StatelessWidget {
  const _Preferences({
    required this.auth,
    required this.themeMode,
    required this.language,
    required this.onThemeChanged,
    required this.onLanguageChanged,
  });

  static const _languages = {
    'be': 'Беларуская',
    'de': 'Deutsch',
    'en': 'English',
    'pl': 'Polski',
    'ru': 'Русский',
    'uk': 'Українська',
  };

  final AuthClient? auth;
  final ThemeMode themeMode;
  final String language;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<String> onLanguageChanged;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return _Pane(
      heading: text.preferences,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (auth case final client?) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(text.authAccount),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AuthPage(client: client),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          _PreferenceMenu<ThemeMode>(
            title: text.appearance,
            icon: Icons.contrast,
            selected: themeMode,
            choices: {
              ThemeMode.system: text.system,
              ThemeMode.light: text.light,
              ThemeMode.dark: text.dark,
            },
            onSelected: onThemeChanged,
          ),
          const SizedBox(height: 12),
          _PreferenceMenu<String>(
            title: text.language,
            icon: Icons.language,
            selected: language,
            choices: {'': text.system, ..._languages},
            onSelected: onLanguageChanged,
          ),
        ],
      ),
    );
  }
}

class _PreferenceMenu<T> extends StatelessWidget {
  const _PreferenceMenu({
    required this.title,
    required this.icon,
    required this.selected,
    required this.choices,
    required this.onSelected,
  });

  final String title;
  final IconData icon;
  final T selected;
  final Map<T, String> choices;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Card(
    child: PopupMenuButton<T>(
      tooltip: title,
      initialValue: selected,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final choice in choices.entries)
          PopupMenuItem<T>(value: choice.key, child: Text(choice.value)),
      ],
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(choices[selected]!),
        trailing: const Icon(Icons.unfold_more),
      ),
    ),
  );
}

class _Pane extends StatelessWidget {
  const _Pane({required this.heading, required this.child});

  final String heading;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Center(
        child: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(r'$nap', style: theme.textTheme.titleLarge),
              const SizedBox(height: 26),
              Text(heading, style: theme.textTheme.displaySmall),
              const SizedBox(height: 20),
              child,
            ],
          ),
        ),
      ),
    );
  }
}
