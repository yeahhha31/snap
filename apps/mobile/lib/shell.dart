import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'analytics_page.dart';
import 'auth_client.dart';
import 'auth_page.dart';
import 'debts_page.dart';
import 'daily_budget.dart';
import 'device_sync.dart';
import 'device_sync_page.dart';
import 'finance_page.dart';
import 'finance_calendar_page.dart';
import 'income_page.dart';
import 'payments_page.dart';
import 'l10n/app_localizations.dart';
import 'local_finances.dart';
import 'local_ledger.dart';
import 'membership.dart';
import 'snap_plus_page.dart';

class SnapShell extends StatefulWidget {
  const SnapShell({
    super.key,
    this.auth,
    this.ledger,
    this.deviceSync,
    this.membership,
    required this.themeMode,
    required this.language,
    required this.onThemeChanged,
    required this.onLanguageChanged,
    required this.dailyBudget,
    required this.onDailyBudgetChanged,
  });

  final AuthClient? auth;
  final LocalLedger? ledger;
  final DeviceSync? deviceSync;
  final MembershipAccess? membership;
  final ThemeMode themeMode;
  final String language;
  final DailyBudgetSettings dailyBudget;
  final ValueChanged<DailyBudgetSettings> onDailyBudgetChanged;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<String> onLanguageChanged;

  @override
  State<SnapShell> createState() => _SnapShellState();
}

class _SnapShellState extends State<SnapShell> {
  static const _quickIndex = 2;
  int _destination = 0;
  bool _quickOpen = false;
  bool _hideAmounts = false;

  Future<void> _selectDestination(int index) async {
    if (index != _quickIndex) {
      setState(() => _destination = index);
      return;
    }
    if (widget.ledger case final ledger?) {
      if (_quickOpen) return;
      _quickOpen = true;
      try {
        await openLocalQuickAdd(context, ledger);
      } finally {
        _quickOpen = false;
      }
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
    final ledger = widget.ledger;
    Widget preferences({bool profile = false}) => _Preferences(
      auth: widget.auth,
      deviceSync: widget.deviceSync,
      membership: widget.membership,
      ledger: ledger,
      hideAmounts: _hideAmounts,
      themeMode: widget.themeMode,
      language: widget.language,
      onThemeChanged: widget.onThemeChanged,
      onLanguageChanged: widget.onLanguageChanged,
      profile: profile,
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ledger != null
            ? switch (_destination) {
                4 => preferences(),
                _ => LocalFinances(
                  ledger: ledger,
                  membership: widget.membership,
                  deviceSync: widget.deviceSync,
                  dailyBudget: widget.dailyBudget,
                  onDailyBudgetChanged: widget.onDailyBudgetChanged,
                  section: switch (_destination) {
                    1 => LocalSection.history,
                    3 => LocalSection.goals,
                    _ => LocalSection.home,
                  },
                  hideAmounts: _hideAmounts,
                  onToggleAmounts: () =>
                      setState(() => _hideAmounts = !_hideAmounts),
                  onHistory: () => _selectDestination(1),
                  onGoals: () => _selectDestination(3),
                  onPreferences: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        appBar: AppBar(),
                        body: preferences(profile: true),
                      ),
                    ),
                  ),
                ),
              }
            : IndexedStack(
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
                  preferences(),
                ],
              ),
      ),
      bottomNavigationBar: ledger == null
          ? NavigationBar(
              selectedIndex: _destination,
              onDestinationSelected: _selectDestination,
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  label: text.home,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: text.history,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.add_circle),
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
            )
          : _FinanceNavigation(
              selected: _destination,
              onSelect: _selectDestination,
            ),
    );
  }
}

class _FinanceNavigation extends StatelessWidget {
  const _FinanceNavigation({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final items = [
      (Icons.home_outlined, text.home),
      (Icons.history, text.history),
      (Icons.add, text.quickAdd),
      (Icons.track_changes_outlined, text.savingsTab),
      (Icons.more_horiz, text.more),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(34),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer.withValues(
                  alpha: .84,
                ),
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(34),
              ),
              child: Row(
                children: [
                  for (final (index, item) in items.indexed)
                    Expanded(
                      child: index == 2
                          ? Center(
                              heightFactor: 1,
                              child: IconButton.filled(
                                key: const ValueKey('quick-entry'),
                                tooltip: item.$2,
                                onPressed: () => onSelect(index),
                                style: IconButton.styleFrom(
                                  fixedSize: const Size.square(54),
                                  backgroundColor: theme.colorScheme.primary,
                                  foregroundColor: theme.colorScheme.onPrimary,
                                ),
                                icon: Icon(item.$1, size: 28),
                              ),
                            )
                          : Semantics(
                              selected: selected == index,
                              button: true,
                              child: InkWell(
                                onTap: () => onSelect(index),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        item.$1,
                                        color: selected == index
                                            ? theme.colorScheme.onSurface
                                            : null,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.$2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: selected == index
                                                  ? theme.colorScheme.onSurface
                                                  : theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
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
    required this.deviceSync,
    required this.membership,
    required this.ledger,
    required this.hideAmounts,
    required this.themeMode,
    required this.language,
    required this.onThemeChanged,
    required this.onLanguageChanged,
    required this.profile,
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
  final DeviceSync? deviceSync;
  final MembershipAccess? membership;
  final LocalLedger? ledger;
  final bool hideAmounts;
  final bool profile;
  final ThemeMode themeMode;
  final String language;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<String> onLanguageChanged;

  List<Widget> _financeLinks(
    BuildContext context,
    LocalLedger local,
    AppLocalizations text,
  ) => [
    Card(
      child: ListTile(
        leading: const Icon(Icons.donut_large_outlined),
        title: Text(text.analyticsTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => AnalyticsPage(
              ledger: local,
              hideAmounts: hideAmounts,
              membership: membership,
            ),
          ),
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: const Icon(Icons.request_quote_outlined),
        title: Text(text.debtsTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => DebtsPage(ledger: local, hideAmounts: hideAmounts),
          ),
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: const Icon(Icons.event_note_outlined),
        title: Text(text.plannedPayments),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                PaymentsPage(ledger: local, hideAmounts: hideAmounts),
          ),
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: const Icon(Icons.subscriptions_outlined),
        title: Text(text.subscriptionsTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => PaymentsPage(
              ledger: local,
              hideAmounts: hideAmounts,
              subscriptions: true,
            ),
          ),
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: const Icon(Icons.south_west),
        title: Text(text.incomeSources),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => IncomePage(ledger: local, hideAmounts: hideAmounts),
          ),
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: const Icon(Icons.calendar_month_outlined),
        title: Text(text.financeCalendarTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                FinanceCalendarPage(ledger: local, hideAmounts: hideAmounts),
          ),
        ),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final deviceLedger = ledger != null;
    return _Pane(
      heading: deviceLedger
          ? (profile ? text.profileTab : text.more)
          : text.preferences,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (ledger != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.stars_outlined),
                title: Text(text.snapPlus),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => SnapPlusPage(access: membership),
                  ),
                ),
              ),
            ),
          if (!profile && ledger != null) ...[
            ..._financeLinks(context, ledger!, text),
          ],
          if (deviceLedger)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(text.deviceStorage),
            ),
          if (deviceSync case final sync?)
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_sync_outlined),
                title: Text(text.deviceSyncTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => DeviceSyncPage(sync: sync)),
                ),
              ),
            ),
          if (auth case final client?) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(
                  deviceLedger ? text.cloudAccount : text.authAccount,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AuthPage(client: client),
                  ),
                ),
              ),
            ),
            if (deviceLedger)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: Text(text.cloudLedger),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FinancePage(client: client),
                    ),
                  ),
                ),
              ),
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
