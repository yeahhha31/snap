import 'dart:async';

import 'package:flutter/services.dart';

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
import 'snap_companion.dart';
import 'snap_reminders.dart';
import 'snap_reminders_page.dart';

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
    this.reminders,
    required this.showCompanionAmounts,
    required this.onCompanionAmountsChanged,
    required this.onDailyBudgetChanged,
  });

  final AuthClient? auth;
  final LocalLedger? ledger;
  final DeviceSync? deviceSync;
  final MembershipAccess? membership;
  final ThemeMode themeMode;
  final String language;
  final DailyBudgetSettings dailyBudget;
  final SnapReminders? reminders;
  final bool showCompanionAmounts;
  final ValueChanged<bool> onCompanionAmountsChanged;
  final ValueChanged<DailyBudgetSettings> onDailyBudgetChanged;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<String> onLanguageChanged;

  @override
  State<SnapShell> createState() => _SnapShellState();
}

class _SnapShellState extends State<SnapShell> {
  static const _historyIndex = 1;
  static const _quickIndex = 2;
  int _destination = 0;
  double _backSwipeDistance = 0;
  bool _quickOpen = false;
  bool _hideAmounts = false;
  Timer? _companionTimer;
  bool _drainingWatch = false;
  bool _companionRefreshPending = false;

  @override
  void initState() {
    super.initState();
    if (SnapReminders.supported && widget.ledger != null) {
      widget.ledger!.addListener(_queueCompanion);
      widget.membership?.addListener(_queueCompanion);
      SnapReminders.channel.setMethodCallHandler((call) async {
        if (call.method == 'quickActionAvailable') await _openWidgetAction();
        if (call.method == 'companionAvailable') _queueCompanion();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openWidgetAction();
        _queueCompanion();
      });
    }
  }

  @override
  void dispose() {
    _companionTimer?.cancel();
    widget.ledger?.removeListener(_queueCompanion);
    widget.membership?.removeListener(_queueCompanion);
    if (SnapReminders.supported) {
      SnapReminders.channel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SnapShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dailyBudget != widget.dailyBudget ||
        oldWidget.language != widget.language ||
        oldWidget.showCompanionAmounts != widget.showCompanionAmounts) {
      _queueCompanion();
    }
  }

  void _queueCompanion() {
    if (!mounted || !SnapReminders.supported) return;
    _companionTimer?.cancel();
    _companionTimer = Timer(
      const Duration(milliseconds: 300),
      _publishCompanion,
    );
  }

  Future<void> _publishCompanion() async {
    final ledger = widget.ledger;
    if (!mounted || ledger == null) return;
    if (_drainingWatch) {
      _companionRefreshPending = true;
      return;
    }
    final membership = widget.membership;
    final owner = membership?.account;
    final current = membership?.current;
    final now = DateTime.now();
    _drainingWatch = true;
    try {
      final snapshot = await ledger.read();
      if (!mounted) return;
      if (membership?.account != owner || membership?.current != current) {
        _companionRefreshPending = true;
        return;
      }
      final text = AppLocalizations.of(context)!;
      final locale = Localizations.localeOf(context).toLanguageTag();
      if (snapshot == null || owner == null || current?.isPlusAt(now) != true) {
        await SnapReminders.channel.invokeMethod<void>(
          'publishCompanion',
          <String, Object>{},
        );
        return;
      }
      final expiry = current!.expiresAt;
      final verifiedWindow = now.add(const Duration(minutes: 5));
      final widgetWindow = now.add(const Duration(days: 1));
      await SnapReminders.channel.invokeMethod<void>(
        'publishCompanion',
        companionSnapshot(
          snapshot,
          widget.dailyBudget,
          text,
          locale,
          now,
          owner: owner,
          hide: !widget.showCompanionAmounts || _hideAmounts,
          widgetAccessUntil: expiry != null && expiry.isBefore(widgetWindow)
              ? expiry
              : widgetWindow,
          accessUntil: expiry != null && expiry.isBefore(verifiedWindow)
              ? expiry
              : verifiedWindow,
        ),
      );
      final items =
          await SnapReminders.channel.invokeListMethod<Object?>(
            'watchDrafts',
          ) ??
          [];
      for (final item in items) {
        if (!ledger.canUsePlus || membership?.account != owner) break;
        if (item is! Map || item.keys.any((key) => key is! String)) continue;
        final row = Map<String, dynamic>.from(item);
        final id = row['id'];
        if (id is! String) continue;
        final entry = companionOperation(row, snapshot, owner);
        if (entry == null) continue;
        try {
          await ledger.record(entry);
          await SnapReminders.channel.invokeMethod<void>('ackWatchDraft', id);
        } on LedgerInvalid {
          // Keep the draft if the account was archived or the ledger needs review.
        }
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    } finally {
      _drainingWatch = false;
      if (_companionRefreshPending) {
        _companionRefreshPending = false;
        _queueCompanion();
      }
    }
  }

  Future<void> _openWidgetAction() async {
    if (!mounted || _quickOpen) return;
    final ledger = widget.ledger;
    if (ledger == null) return;
    try {
      final kind = await SnapReminders.channel.invokeMethod<String>(
        'takeQuickAction',
      );
      if (!mounted ||
          _quickOpen ||
          (kind != 'income' && kind != 'expense' && kind != 'menu')) {
        return;
      }
      _quickOpen = true;
      try {
        await openLocalQuickAdd(
          context,
          ledger,
          initialKind: kind,
          hideAmounts: _hideAmounts,
        );
      } finally {
        _quickOpen = false;
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> _selectDestination(int index) async {
    if (index != _quickIndex) {
      setState(() => _destination = index);
      return;
    }
    if (widget.ledger case final ledger?) {
      if (_quickOpen) return;
      _quickOpen = true;
      try {
        await openLocalQuickAdd(context, ledger, hideAmounts: _hideAmounts);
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
      reminders: widget.reminders,
      showCompanionAmounts: widget.showCompanionAmounts,
      onCompanionAmountsChanged: widget.onCompanionAmountsChanged,
    );
    final content = SafeArea(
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
                  _historyIndex => LocalSection.history,
                  3 => LocalSection.goals,
                  _ => LocalSection.home,
                },
                hideAmounts: _hideAmounts,
                onToggleAmounts: () {
                  setState(() => _hideAmounts = !_hideAmounts);
                  _queueCompanion();
                },
                onHistory: () => _selectDestination(_historyIndex),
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
                  heading: text.capitalTab,
                  description: text.goalsDescription,
                  icon: Icons.account_balance_outlined,
                ),
                preferences(),
              ],
            ),
    );
    final backDirection = Directionality.of(context) == TextDirection.ltr
        ? 1
        : -1;
    final atHome = _destination == 0;
    return Scaffold(
      body: PopScope(
        canPop: atHome,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !atHome) unawaited(_selectDestination(0));
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            if (!atHome)
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                width: 20,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) => _backSwipeDistance = 0,
                  onHorizontalDragUpdate: (details) {
                    _backSwipeDistance += details.delta.dx * backDirection;
                  },
                  onHorizontalDragEnd: (details) {
                    final velocity =
                        (details.primaryVelocity ?? 0) * backDirection;
                    if (_backSwipeDistance >= 56 ||
                        (_backSwipeDistance >= 18 && velocity > 450)) {
                      unawaited(_selectDestination(0));
                    }
                  },
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: ledger == null
          ? NavigationBar(
              selectedIndex: _destination,
              onDestinationSelected: _selectDestination,
              destinations: [
                NavigationDestination(
                  icon: _BottomNavIcon(icon: null, selected: _destination == 0),
                  label: text.home,
                ),
                NavigationDestination(
                  icon: _BottomNavIcon(
                    icon: Icons.receipt_long_outlined,
                    selected: _destination == _historyIndex,
                  ),
                  label: text.history,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.add_circle),
                  label: text.quickAdd,
                ),
                NavigationDestination(
                  icon: _BottomNavIcon(
                    icon: Icons.account_balance_outlined,
                    selected: _destination == 3,
                  ),
                  label: text.capitalTab,
                ),
                NavigationDestination(
                  icon: _BottomNavIcon(
                    icon: Icons.more_horiz,
                    selected: _destination == 4,
                  ),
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
      (null, text.home),
      (Icons.history, text.history),
      (Icons.add, text.quickAdd),
      (Icons.account_balance_outlined, text.capitalTab),
      (Icons.more_horiz, text.more),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, selected == 0 ? 0 : 8),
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
              child: Material(
                type: MaterialType.transparency,
                child: Row(
                  children: [
                    for (final (index, item) in items.indexed)
                      Expanded(
                        child: index == 2
                            ? Semantics(
                                label: text.quickAdd,
                                button: true,
                                child: InkWell(
                                  key: const ValueKey('quick-entry'),
                                  onTap: () => onSelect(index),
                                  borderRadius: BorderRadius.circular(20),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Center(
                                      heightFactor: 1,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: theme.colorScheme.primary,
                                          shape: BoxShape.circle,
                                        ),
                                        child: SizedBox.square(
                                          dimension: 42,
                                          child: Icon(
                                            item.$1,
                                            size: 23,
                                            color: theme.colorScheme.onPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : Semantics(
                                selected: selected == index,
                                button: true,
                                child: InkWell(
                                  onTap: () => onSelect(index),
                                  borderRadius: BorderRadius.circular(20),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _BottomNavIcon(
                                          icon: item.$1,
                                          selected: selected == index,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          item.$2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: selected == index
                                                    ? theme
                                                          .colorScheme
                                                          .onSurface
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
      ),
    );
  }
}

class _BottomNavIcon extends StatelessWidget {
  const _BottomNavIcon({required this.icon, required this.selected});

  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = selected
        ? colors.onSurface
        : IconTheme.of(context).color ?? colors.onSurfaceVariant;
    return SizedBox.square(
      dimension: 24,
      child: AnimatedScale(
        scale: selected ? 1.16 : 1,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        child: icon == null
            ? CustomPaint(painter: _HomeIconPainter(color))
            : Icon(
                icon,
                // The bank glyph nearly fills its box, unlike the other tabs.
                size: icon == Icons.account_balance_outlined ? 21 : 24,
                color: color,
              ),
      ),
    );
  }
}

class _HomeIconPainter extends CustomPainter {
  const _HomeIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..moveTo(3.3, 10.5)
      ..lineTo(12, 3.8)
      ..lineTo(20.7, 10.5)
      ..lineTo(20.7, 20.2)
      ..lineTo(14.5, 20.2)
      ..lineTo(14.5, 14.5)
      ..lineTo(9.5, 14.5)
      ..lineTo(9.5, 20.2)
      ..lineTo(3.3, 20.2)
      ..close();
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.15
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_HomeIconPainter oldDelegate) =>
      oldDelegate.color != color;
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
    this.reminders,
    required this.showCompanionAmounts,
    required this.onCompanionAmountsChanged,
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
  final SnapReminders? reminders;
  final bool showCompanionAmounts;
  final ValueChanged<bool> onCompanionAmountsChanged;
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
    if (SnapReminders.supported)
      Card(
        child: SwitchListTile(
          title: Text(text.companionShowAmounts),
          value: showCompanionAmounts,
          onChanged: onCompanionAmountsChanged,
        ),
      ),
    if (reminders case final controller?)
      Card(
        child: ListTile(
          leading: const Icon(Icons.notifications_none),
          title: Text(text.systemReminders),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => SnapRemindersPage(reminders: controller),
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
                    builder: (_) =>
                        SnapPlusPage(access: membership, reminders: reminders),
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
