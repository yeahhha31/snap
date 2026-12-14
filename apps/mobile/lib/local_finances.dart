import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_activity.dart';
import 'debt.dart';
import 'daily_budget.dart';
import 'daily_budget_page.dart';
import 'debts_page.dart';
import 'device_sync.dart';
import 'finance_categories.dart';
import 'finance_category_chart.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'goal_artwork.dart';
import 'goal_automation_page.dart';
import 'goal_plan.dart';
import 'history_query.dart';
import 'history_view.dart';
import 'income_page.dart';
import 'income_source.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'membership.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';
import 'overview_balance.dart';
import 'payments_page.dart';
import 'planned_payment.dart';
import 'theme.dart';

enum LocalSection { home, history, goals }

enum _GoalCompletionAction { mark, purchase, archive }

class LocalFinances extends StatefulWidget {
  const LocalFinances({
    super.key,
    required this.ledger,
    required this.section,
    required this.onHistory,
    required this.onPreferences,
    required this.onGoals,
    required this.hideAmounts,
    required this.onToggleAmounts,
    this.membership,
    this.deviceSync,
    required this.dailyBudget,
    required this.onDailyBudgetChanged,
  });

  final LocalLedger ledger;
  final MembershipAccess? membership;
  final DeviceSync? deviceSync;
  final DailyBudgetSettings dailyBudget;
  final ValueChanged<DailyBudgetSettings> onDailyBudgetChanged;
  final LocalSection section;
  final VoidCallback onHistory;
  final VoidCallback onPreferences;
  final VoidCallback onGoals;
  final bool hideAmounts;
  final VoidCallback onToggleAmounts;

  @override
  State<LocalFinances> createState() => _LocalFinancesState();
}

Future<void> openLocalQuickAdd(
  BuildContext context,
  LocalLedger ledger, {
  String? initialKind,
}) async {
  final text = AppLocalizations.of(context)!;
  final LedgerSnapshot? data;
  try {
    data = await ledger.read();
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.localLoadFailed)));
    }
    return;
  }
  if (!context.mounted) return;
  final accounts = _active(data?.accounts ?? []);
  final kinds = operationKinds(text);
  final currencies = accounts.map((row) => row['currency']).toSet();
  if ((initialKind == 'expense' || initialKind == 'income') &&
      accounts.isNotEmpty) {
    await openLocalFinanceEditor(
      context,
      ledger,
      kind: initialKind!,
      accounts: accounts,
    );
    return;
  }
  final options = {
    if (accounts.isEmpty) 'account': (Icons.add_card, text.financeAddAccount),
    if (accounts.isNotEmpty) ...{
      if (accounts.length > currencies.length)
        'transfer': (Icons.swap_horiz, kinds['transfer']!),
      if (currencies.length > 1)
        'exchange': (Icons.currency_exchange, kinds['exchange']!),
      'debt': (Icons.request_quote_outlined, text.debtAdd),
    },
  };
  final choice = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    builder: (context) => SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  r'$nap',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
              IconButton(
                tooltip: text.close,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (accounts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              text.quickEntryPrompt,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 22,
              runSpacing: 12,
              children: [
                for (final (kind, arrow) in [
                  ('income', Icons.south_west),
                  ('expense', Icons.north_east),
                ])
                  _QuickEntryButton(
                    icon: arrow,
                    label: kinds[kind]!,
                    onPressed: () => Navigator.pop(context, kind),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          for (final option in options.entries)
            ListTile(
              leading: Icon(option.value.$1),
              title: Text(option.value.$2),
              onTap: () => Navigator.pop(context, option.key),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'debt') {
    await openDebtEditor(context, ledger, data!);
    return;
  }
  await openLocalFinanceEditor(
    context,
    ledger,
    account: choice == 'account',
    kind: choice == 'account' ? 'expense' : choice,
    accounts: accounts,
  );
}

class _QuickEntryButton extends StatelessWidget {
  const _QuickEntryButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SizedBox(
      width: 92,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: label,
            child: Material(
              color: colors.secondaryContainer,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: SizedBox.square(
                dimension: 68,
                child: IconButton(
                  icon: Icon(icon),
                  iconSize: 28,
                  color: colors.onSecondaryContainer,
                  onPressed: onPressed,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                canRequestFocus: false,
                borderRadius: BorderRadius.circular(8),
                onTap: onPressed,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

List<JournalEntry> _active(List<JournalEntry> accounts) =>
    accounts.where((row) => row['archived'] != true).toList();

List<JournalEntry> _ordered(List<JournalEntry> operations) {
  final ordered = [...operations]
    ..sort((first, second) {
      final byDate = DateTime.parse(second['occurred_at'] as String)
          .compareTo(DateTime.parse(first['occurred_at'] as String));
      if (byDate != 0) return byDate;
      return (second['client_id'] as String).compareTo(
        first['client_id'] as String,
      );
    });
  return ordered;
}

class _LocalFinancesState extends State<LocalFinances> {
  late Future<LedgerSnapshot?> _data = widget.ledger.read();
  bool get _hidden => widget.hideAmounts;
  final _historySearch = TextEditingController();
  HistoryQuery _historyQuery = const HistoryQuery();
  ActivityPeriod _period = ActivityPeriod.month;

  @override
  void initState() {
    super.initState();
    widget.ledger.addListener(_reload);
    widget.membership?.addListener(_membershipChanged);
  }

  @override
  void dispose() {
    widget.ledger.removeListener(_reload);
    widget.membership?.removeListener(_membershipChanged);
    _historySearch.dispose();
    super.dispose();
  }

  void _membershipChanged() => setState(() {});

  void _reload() {
    final updated = widget.ledger.read();
    setState(() {
      _data = updated;
    });
  }

  void _account({JournalEntry? entry, bool goal = false}) =>
      openLocalFinanceEditor(
        context,
        widget.ledger,
        account: true,
        existing: entry,
        goal: goal,
      );

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return FutureBuilder<LedgerSnapshot?>(
      future: _data,
      builder: (context, snapshot) {
        final accounts = snapshot.data?.accounts ?? [];
        final section = widget.section;
        final operations = snapshot.data?.operations ?? [];
        if (section == LocalSection.history &&
            operations.isNotEmpty &&
            !snapshot.hasError) {
          return HistoryView(
            accounts: accounts,
            operations: operations,
            deviceSync: widget.deviceSync,
            query: _historyQuery,
            search: _historySearch,
            onQuery: (query) => setState(() => _historyQuery = query),
            hideAmounts: _hidden,
            onToggleAmounts: widget.onToggleAmounts,
            onAction: (action, entry) =>
                _historyAction(action, entry, accounts, text),
            onCategorizeMany: widget.ledger.canUsePlus
                ? (entries) => _editCategories(entries, text)
                : null,
          );
        }

        return ListView(
          key: PageStorageKey(section),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          children: [
            if (section == LocalSection.home)
              Row(
                children: [
                  Expanded(
                    child: Text(r'$nap', style: theme.textTheme.headlineMedium),
                  ),
                  IconButton.filledTonal(
                    tooltip: text.profileTab,
                    onPressed: widget.onPreferences,
                    icon: const Icon(Icons.person_outline),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(48),
                    ),
                  ),
                ],
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  section == LocalSection.history
                      ? text.historyTitle
                      : text.goalsTitle,
                  style: theme.textTheme.headlineMedium,
                ),
              ),
            const SizedBox(height: 12),
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData)
              const LinearProgressIndicator()
            else if (snapshot.hasError) ...[
              Text(text.localLoadFailed),
              TextButton(onPressed: _reload, child: Text(text.financeRefresh)),
            ] else
              ...switch (section) {
                LocalSection.home => _home(
                  accounts,
                  _ordered(operations),
                  snapshot.data?.payments ?? [],
                  snapshot.data?.debts ?? [],
                  snapshot.data?.incomeSources ?? [],
                  text,
                ),
                LocalSection.history => [_emptyHistory(accounts, text)],
                LocalSection.goals => _goals(accounts, text),
              },
          ],
        );
      },
    );
  }

  List<Widget> _home(
    List<JournalEntry> accounts,
    List<JournalEntry> operations,
    List<PlannedPayment> payments,
    List<Debt> debts,
    List<IncomeSource> incomeSources,
    AppLocalizations text,
  ) {
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final activeAccounts = _active(accounts);
    final included = activeAccounts.where(
      (row) => row['include_in_balance'] == true,
    );
    final activeTotals = <String, BigInt>{};
    for (final row in included) {
      final currency = row['currency'] as String;
      activeTotals[currency] =
          (activeTotals[currency] ?? BigInt.zero) +
          BigInt.from(row['balance_minor'] as int);
    }
    final now = DateTime.now();
    final budgetSettings = widget.ledger.canUsePlus
        ? widget.dailyBudget
        : const DailyBudgetSettings();
    final budgetEnds = budgetSettings.endDates(accounts, incomeSources, now);
    final budgets = monthBudget(
      accounts: accounts,
      payments: payments,
      debts: debts,
      today: now,
      through: budgetEnds,
    );
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    final start = activityWindow(_period, now).from;
    final cashFlow = MonthlyActivity(
      accounts,
      operations,
      now,
      start: start,
    ).totals;
    final byId = {for (final row in activeAccounts) row['id']: row};
    final goal = activeAccounts
        .where((row) => row['goal_target_minor'] != null)
        .firstOrNull;
    final upcoming =
        payments
            .where(
              (payment) =>
                  !payment.paused &&
                  !payment.archived &&
                  byId.containsKey(payment.accountId),
            )
            .toList()
          ..sort((a, b) => a.due.compareTo(b.due));
    return [
      if (activeAccounts.isEmpty)
        FinanceEmptyState(
          icon: Icons.account_balance_wallet_outlined,
          title: text.firstAccountTitle,
          description: text.firstAccountDescription,
          actionLabel: text.financeAddAccount,
          onAction: () => _account(),
        )
      else ...[
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              text.totalBalance,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            IconButton(
              tooltip: _hidden ? text.showAmounts : text.hideAmounts,
              onPressed: widget.onToggleAmounts,
              iconSize: 18,
              icon: Icon(
                _hidden
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ],
        ),
        if (activeTotals.isEmpty)
          Text(
            '—',
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall,
          ),
        for (final total in activeTotals.entries)
          _overviewBalance(
            total,
            included,
            operations,
            now,
            start,
            locale,
            text,
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (final period in [
              ActivityPeriod.week,
              ActivityPeriod.month,
              ActivityPeriod.year,
            ])
              ChoiceChip(
                label: Text(text.analyticsPeriodLabel(period.name)),
                selected: _period == period,
                onSelected: (_) => setState(() => _period = period),
                showCheckmark: false,
                shape: const StadiumBorder(),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final currency in {...activeTotals.keys, ...cashFlow.keys}) ...[
          Row(
            children: [
              Expanded(
                child: _flow(
                  text.historyIncome,
                  cashFlow[currency]?.income ?? BigInt.zero,
                  currency,
                  true,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _flow(
                  text.historyExpenses,
                  cashFlow[currency]?.expenses ?? BigInt.zero,
                  currency,
                  false,
                ),
              ),
            ],
          ),
        ],
        for (final item in budgets.entries)
          Card(
            color: const Color(0xFF151515),
            child: InkWell(
              onTap: widget.ledger.canUsePlus
                  ? () => _editDailyBudget(budgets.keys.toList())
                  : _openPayments,
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            text.availableToday,
                            style: const TextStyle(color: Color(0xFFB6B6B6)),
                          ),
                        ),
                        const Icon(
                          Icons.north_east,
                          color: Colors.white,
                          size: 18,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _exactMoney(
                        budgetSettings.dailyAmount(item.value.daily, item.key),
                        item.key,
                      ),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      [
                        if (budgetEnds[item.key] case final end?)
                          text.dailyThrough(
                            DateFormat.yMMMd(locale).format(end),
                          )
                        else
                          text.toMonthEnd,
                        if (!_hidden && item.value.reserved > BigInt.zero)
                          text.paymentReserved(
                            formatExactMoney(
                              item.value.reserved,
                              item.key,
                              locale,
                            ),
                          ),
                        if (!_hidden && item.value.free.isNegative)
                          text.budgetDeficit,
                      ].join('\n'),
                      style: const TextStyle(color: Color(0xFFB6B6B6)),
                    ),
                    if (!budgetEnds.containsKey(item.key)) ...[
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: now.day / lastDay,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(4),
                        backgroundColor: const Color(0xFF454545),
                        color: Colors.white,
                        semanticsLabel: text.toMonthEnd,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
      if (goal != null) ...[
        Card(
          child: InkWell(
            onTap: widget.onGoals,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  title: Text(text.overviewGoal),
                  subtitle: Text(goal['name'] as String),
                  trailing: const Icon(Icons.chevron_right),
                ),
                if (GoalModel.fromId(goal['goal_model']) case final model?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: GoalArtwork(
                      model: model,
                      progress: _goalFraction(goal),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
      if (accounts.isNotEmpty) ...[
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Text(text.accountList, style: theme.textTheme.titleLarge),
        ),
        Card(
          child: Column(
            children: [
              for (final row in accounts.where(
                (row) => row['goal_deleted'] != true,
              ))
                ListTile(
                  leading: Icon(
                    row['goal_target_minor'] != null
                        ? Icons.savings_outlined
                        : Icons.account_balance_wallet_outlined,
                  ),
                  title: Text(row['name'] as String),
                  subtitle: row['archived'] == true
                      ? Text(text.financeArchived)
                      : null,
                  trailing: Text(
                    _money(
                      row['balance_minor'] as int,
                      row['currency'] as String,
                    ),
                  ),
                  onTap: () => _account(
                    entry: row,
                    goal: row['goal_target_minor'] != null,
                  ),
                ),
            ],
          ),
        ),
      ],
      if (incomeSources.any(
        (source) =>
            !source.archived &&
            source.remind &&
            source.due != null &&
            !source.due!.isAfter(calendarDay(now)) &&
            byId.containsKey(source.accountId),
      ))
        Card(
          child: ListTile(
            leading: const Icon(Icons.south_west),
            title: Text(text.incomeAwaiting),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    IncomePage(ledger: widget.ledger, hideAmounts: _hidden),
              ),
            ),
          ),
        ),
      if (upcoming.isNotEmpty) ...[
        Card(
          child: Column(
            children: [
              ListTile(
                title: Text(
                  text.overviewUpcoming,
                  style: theme.textTheme.titleLarge,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openPayments,
              ),
              for (final payment in upcoming.take(3))
                ListTile(
                  leading: Icon(switch (payment.category) {
                    PaymentCategory.internet => Icons.wifi,
                    PaymentCategory.mobile => Icons.smartphone_outlined,
                    PaymentCategory.rent => Icons.home_outlined,
                    _ => Icons.event_note_outlined,
                  }),
                  title: Text(payment.name),
                  subtitle: Text(
                    payment.waitingForFunds
                        ? text.paymentPendingFunds
                        : payment.due.isBefore(calendarDay(now))
                        ? text.paymentOverdue
                        : payment.shouldRemindOn(calendarDay(now))
                        ? text.paymentReminderReady
                        : DateFormat.MMMd(locale).format(payment.due),
                  ),
                  trailing: Text(
                    _money(
                      payment.amountMinor,
                      byId[payment.accountId]!['currency'] as String,
                    ),
                  ),
                  onTap: _openPayments,
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: Text(
              text.overviewTransactions,
              style: theme.textTheme.titleLarge,
            ),
          ),
          TextButton(
            onPressed: widget.onHistory,
            style: TextButton.styleFrom(foregroundColor: snapAccent),
            child: Text(text.historyAll),
          ),
        ],
      ),
      if (operations.isEmpty && activeAccounts.isNotEmpty)
        _emptyHistory(accounts, text)
      else if (operations.isNotEmpty)
        ..._recent(accounts, operations.take(3), now, text),
    ];
  }

  Widget _overviewBalance(
    MapEntry<String, BigInt> total,
    Iterable<JournalEntry> included,
    List<JournalEntry> operations,
    DateTime now,
    DateTime start,
    String locale,
    AppLocalizations text,
  ) {
    final theme = Theme.of(context);
    final series = _hidden
        ? <BigInt>[]
        : overviewBalanceSeries(
            includedAccounts: included,
            operations: operations,
            currency: total.key,
            balance: total.value,
            now: now,
            start: start,
          );
    final number = _number(total.value, total.key);
    final change = series.isEmpty ? BigInt.zero : series.last - series.first;
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text.rich(
            TextSpan(
              text: number,
              style: theme.textTheme.displayMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -1.7,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              children: [
                TextSpan(
                  text: '  ${total.key}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (change != BigInt.zero && series.first > BigInt.zero)
          Text(
            '${change.isNegative ? '↘' : '↗'} ${NumberFormat.decimalPercentPattern(locale: locale, decimalDigits: 1).format(change.abs().toDouble() / series.first.toDouble())} · ${text.analyticsPeriodLabel(_period.name)}',
            style: TextStyle(
              color: change.isNegative
                  ? theme.colorScheme.error
                  : snapPositive(theme.brightness),
            ),
          ),
        if (series.any((value) => value != total.value)) ...[
          const SizedBox(height: 18),
          OverviewBalanceChart(
            series: series,
            label:
                '${text.totalBalance} ${total.key} · ${text.analyticsPeriodLabel(_period.name)}',
          ),
        ],
      ],
    );
  }

  String _number(BigInt value, String currency) {
    final formatted = _exactMoney(value, currency);
    return formatted.substring(0, formatted.length - currency.length - 1);
  }

  Future<void> _editDailyBudget(List<String> currencies) async {
    final updated = await Navigator.of(context).push<DailyBudgetSettings>(
      MaterialPageRoute(
        builder: (_) => DailyBudgetPage(
          settings: widget.dailyBudget,
          currencies: currencies,
        ),
      ),
    );
    if (mounted && updated != null && widget.ledger.canUsePlus) {
      widget.onDailyBudgetChanged(updated);
    }
  }

  void _openPayments() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => PaymentsPage(ledger: widget.ledger, hideAmounts: _hidden),
    ),
  );

  Widget _emptyHistory(List<JournalEntry> accounts, AppLocalizations text) {
    final needsAccount = _active(accounts).isEmpty;
    return FinanceEmptyState(
      icon: Icons.receipt_long_outlined,
      title: text.firstTransactionTitle,
      description: needsAccount
          ? text.firstAccountDescription
          : text.firstTransactionDescription,
      actionLabel: needsAccount ? text.financeAddAccount : text.quickAdd,
      onAction: needsAccount
          ? () => _account()
          : () => openLocalQuickAdd(context, widget.ledger),
    );
  }

  List<Widget> _recent(
    List<JournalEntry> accounts,
    Iterable<JournalEntry> operations,
    DateTime now,
    AppLocalizations text,
  ) {
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final byId = {for (final row in accounts) row['id']: row};
    final kinds = {
      ...operationKinds(text),
      'refund': text.historyRefund,
      'debt_in': text.debtPrincipalIn,
      'debt_out': text.debtPrincipalOut,
      'debt_cost_in': text.debtCostIn,
      'debt_cost_out': text.debtCostOut,
    };
    final days = queryHistory(
      operations,
      byId,
      const HistoryQuery(),
      categoryName: (key) => categoryLabel(key, text),
      kindName: (key) => kinds[key] ?? key,
    );
    return [
      for (final day in days) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            DateUtils.isSameDay(now, day.date)
                ? text.analyticsPeriodLabel('today')
                : DateFormat.MMMEd(locale).format(day.date),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        for (final entry in day.entries)
          if (byId[entry['account_id']] case final account?)
            Builder(
              builder: (context) {
                final kind = entry['kind'] as String;
                final incoming = const {
                  'income',
                  'refund',
                  'debt_in',
                  'debt_cost_in',
                }.contains(kind);
                final outgoing = const {
                  'expense',
                  'debt_out',
                  'debt_cost_out',
                }.contains(kind);
                final category = activityCategory(entry);
                final currency = account['currency'] as String;
                final showCurrency = byId.values.any(
                  (row) => row['currency'] != currency,
                );
                final amount = BigInt.from(entry['amount_minor'] as int);
                final sign = _hidden
                    ? ''
                    : incoming
                    ? '+'
                    : outgoing
                    ? '−'
                    : '';
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Icon(switch (category) {
                        'dining' => Icons.local_cafe_outlined,
                        'groceries' => Icons.shopping_bag_outlined,
                        _ when incoming =>
                          Icons.account_balance_wallet_outlined,
                        _ when outgoing => Icons.north_east,
                        _ => Icons.swap_horiz,
                      }),
                    ),
                  ),
                  title: Text(
                    entry['name'] as String? ??
                        entry['note'] as String? ??
                        kinds[kind]!,
                  ),
                  subtitle: Text(
                    category == 'none'
                        ? kinds[kind]!
                        : categoryLabel(category, text),
                  ),
                  trailing: Text(
                    '$sign${showCurrency ? _exactMoney(amount, currency) : _number(amount, currency)}',
                    style: TextStyle(
                      color: incoming
                          ? snapPositive(theme.brightness)
                          : theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: widget.onHistory,
                );
              },
            ),
      ],
    ];
  }

  Future<void> _historyAction(
    HistoryAction action,
    JournalEntry entry,
    List<JournalEntry> accounts,
    AppLocalizations text,
  ) async {
    switch (action) {
      case HistoryAction.category:
        await _editCategories([entry], text);
      case HistoryAction.edit:
      case HistoryAction.repeat:
        final edit = action == HistoryAction.edit;
        final eligible = accounts
            .where(
              (account) =>
                  account['archived'] != true ||
                  (edit &&
                      (account['id'] == entry['account_id'] ||
                          account['id'] == entry['destination_id'])),
            )
            .toList();
        final saved = await openLocalFinanceEditor(
          context,
          widget.ledger,
          accounts: eligible,
          operationDraft: entry,
          editOperation: edit,
        );
        if (saved == true && !edit && mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(text.historyRepeated)));
        }
      case HistoryAction.refund:
        await _addRefund(entry, accounts, text);
      case HistoryAction.schedule:
        final today = calendarDay(DateTime.now());
        final draft = PlannedPayment(
          id: '',
          name:
              (entry['name'] ??
                      entry['note'] ??
                      entry['memo'] ??
                      text.financeExpense)
                  as String,
          accountId: entry['account_id'] as String,
          amountMinor: entry['amount_minor'] as int,
          due: today,
          anchorDay: today.day,
          period: PaymentPeriod.monthly,
        ).advance();
        await openPaymentEditor(context, widget.ledger, accounts, draft: draft);
      case HistoryAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(text.historyDelete),
            content: Text(text.historyConfirmDelete),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(text.close),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(text.historyDelete),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        try {
          await widget.ledger.deleteOperation(entry);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(text.historyDeleted),
              action: SnackBarAction(
                label: text.historyUndo,
                onPressed: () => _undoDelete(entry, text),
              ),
            ),
          );
        } on Exception {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(text.historyChangeFailed)));
          }
        }
    }
  }

  Future<void> _addRefund(
    JournalEntry expense,
    List<JournalEntry> accounts,
    AppLocalizations text,
  ) async {
    final currency =
        accounts.firstWhere(
              (account) => account['id'] == expense['account_id'],
            )['currency']
            as String;
    final snapshot = await widget.ledger.read();
    if (!mounted || snapshot == null) return;
    final current = snapshot.operations
        .where((row) => row['client_id'] == expense['client_id'])
        .firstOrNull;
    final available = current == null
        ? 0
        : refundableAmount(current, snapshot.operations);
    if (available <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.historyChangeFailed)));
      return;
    }

    final form = GlobalKey<FormState>();
    var amount = available;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.historyAddRefund),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: moneyInput(available, currency),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: text.financeAmount,
              suffixText: currency,
            ),
            validator: (value) {
              final parsed = minorUnits(value ?? '', currency);
              if (parsed == null || parsed <= 0 || parsed > available) {
                return text.historyRefundAmount;
              }
              return null;
            },
            onSaved: (value) => amount = minorUnits(value!, currency)!,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(context, true);
            },
            child: Text(text.historyAddRefund),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await widget.ledger.recordRefund(
        id: newLedgerId(),
        purchaseId: expense['client_id'] as String,
        amount: amount,
        date: DateTime.now(),
      );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.historyChangeFailed)));
      }
    }
  }

  Future<void> _undoDelete(JournalEntry entry, AppLocalizations text) async {
    try {
      await widget.ledger.restoreOperation(entry);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.historyChangeFailed)));
      }
    }
  }

  Future<void> _editCategories(
    List<JournalEntry> entries,
    AppLocalizations text,
  ) async {
    final bulk = entries.length > 1;
    final entry = entries.first;
    final choices = categoriesFor(entry['kind'] as String);
    final category = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final choice in ['none', ...choices])
              ListTile(
                title: Text(text.ledgerCategoryLabel(choice)),
                selected: !bulk && entry['category'] == choice,
                onTap: () => Navigator.pop(context, choice),
              ),
          ],
        ),
      ),
    );
    if (!mounted || category == null) return;
    try {
      final value = category == 'none' ? null : category;
      if (bulk) {
        await widget.ledger.categorizeMany({
          for (final row in entries) row['client_id'] as String,
        }, value);
      } else {
        await widget.ledger.categorize(entry['client_id'] as String, value);
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      }
    }
  }

  List<Widget> _goals(List<JournalEntry> accounts, AppLocalizations text) {
    final goals =
        accounts
            .where(
              (row) =>
                  row['goal_target_minor'] != null &&
                  row['goal_deleted'] != true,
            )
            .toList()
          ..sort((first, second) {
            final archived = (first['archived'] == true ? 1 : 0).compareTo(
              second['archived'] == true ? 1 : 0,
            );
            return archived != 0
                ? archived
                : goalPriority(first['goal_priority']).index
                      .compareTo(goalPriority(second['goal_priority']).index);
          });
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    if (goals.isEmpty) {
      return [
        FinanceEmptyState(
          icon: Icons.savings_outlined,
          title: text.firstGoalTitle,
          description: text.firstGoalDescription,
          actionLabel: text.addGoal,
          onAction: () => _account(goal: true),
        ),
      ];
    }
    return [
      for (final goal in goals)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionHeading(
                  goal['name'] as String,
                  Icons.edit_outlined,
                  text.editGoal,
                  () => _account(entry: goal, goal: true),
                ),
                if (GoalModel.fromId(goal['goal_model']) case final model?) ...[
                  const SizedBox(height: 8),
                  GoalArtwork(model: model, progress: _goalFraction(goal)),
                  const SizedBox(height: 12),
                  Text(
                    model.label(text),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 4),
                ],
                _goalProgress(goal, text),
                if (goal['goal_reached_target_minor'] ==
                    goal['goal_target_minor'])
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(text.goalReachedTitle),
                  ),
                if (!_hidden &&
                    goal['archived'] != true &&
                    (goal['balance_minor'] as int) >=
                        (goal['goal_target_minor'] as int))
                  FilledButton.tonalIcon(
                    onPressed: () => _goalCompletion(goal, text),
                    icon: const Icon(Icons.celebration_outlined),
                    label: Text(text.goalCompletionActions),
                  ),
                if (goalDeadline(goal['goal_deadline']) case final deadline?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${text.goalDeadline} · ${DateFormat.yMMMd(locale).format(deadline)}',
                    ),
                  ),
                if (goal['goal_paused'] == true)
                  Text(text.goalPaused)
                else if (goalContribution(
                      goal['balance_minor'] as int,
                      goal['goal_target_minor'] as int,
                      goalDeadline(goal['goal_deadline']),
                      now,
                    )
                    case final plan? when goal['archived'] != true)
                  Text(
                    text.goalFundingPlan(
                      _exactMoney(plan.daily, goal['currency'] as String),
                      _exactMoney(plan.monthly, goal['currency'] as String),
                    ),
                  ),
                const SizedBox(height: 18),
                if (goal['archived'] == true)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(text.financeArchived),
                  )
                else ...[
                  if (_active(accounts).any(
                    (row) =>
                        row['id'] != goal['id'] &&
                        row['currency'] == goal['currency'],
                  )) ...[
                    FilledButton.icon(
                      onPressed: () => openLocalFinanceEditor(
                        context,
                        widget.ledger,
                        accounts: _active(accounts),
                        kind: 'transfer',
                        destination: goal['id'] as String,
                      ),
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(text.fundGoal, textAlign: TextAlign.center),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => GoalAutomationPage(
                          ledger: widget.ledger,
                          goal: goal,
                          accounts: accounts,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.autorenew),
                    label: Text(
                      text.goalAutoTitle,
                      textAlign: TextAlign.center,
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => _deleteGoal(goal, accounts, text),
                    icon: const Icon(Icons.delete_outline, size: 19),
                    label: Text(text.goalDelete),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                      minimumSize: const Size(48, 48),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      OutlinedButton.icon(
        onPressed: () => _account(goal: true),
        icon: const Icon(Icons.add),
        label: Text(text.addGoal),
      ),
    ];
  }

  Future<void> _deleteGoal(
    JournalEntry goal,
    List<JournalEntry> accounts,
    AppLocalizations text,
  ) async {
    final balance = goal['balance_minor'] as int;
    final canReturn =
        balance != 0 &&
        goal['archived'] != true &&
        _active(accounts).any(
          (row) =>
              row['id'] != goal['id'] && row['currency'] == goal['currency'],
        );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.goalDelete),
        content: Text(
          balance == 0 ? text.goalDeleteConfirm : text.goalDeleteBalance,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(text.close),
          ),
          if (balance == 0)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(text.goalDelete),
            )
          else if (canReturn)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(text.goalReturnFunds),
            ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (balance != 0) {
      await openLocalFinanceEditor(
        context,
        widget.ledger,
        accounts: _active(accounts),
        kind: 'transfer',
        source: balance > 0 ? goal['id'] as String : null,
        destination: balance < 0 ? goal['id'] as String : null,
      );
      return;
    }
    try {
      await widget.ledger.deleteGoal(goal['id'] as String);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text.goalDeleted),
          action: SnackBarAction(
            label: text.historyUndo,
            onPressed: () async {
              try {
                await widget.ledger.restoreGoal(goal['id'] as String);
              } on Exception {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(text.financeSaveFailed)),
                  );
                }
              }
            },
          ),
        ),
      );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      }
    }
  }

  Future<void> _goalCompletion(JournalEntry goal, AppLocalizations text) async {
    await HapticFeedback.mediumImpact();
    if (!mounted) return;
    final action = await showModalBottomSheet<_GoalCompletionAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.94, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 450),
              curve: Curves.easeOutBack,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (GoalModel.fromId(goal['goal_model']) case final model?)
                    GoalArtwork(model: model, progress: 1),
                  const SizedBox(height: 12),
                  Text(
                    text.goalReachedTitle,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(goal['name'] as String),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (goal['goal_reached_target_minor'] != goal['goal_target_minor'])
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, _GoalCompletionAction.mark),
                child: Text(text.goalMarkReached),
              ),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: Text(text.goalKeepSaving),
            ),
            OutlinedButton(
              onPressed: () =>
                  Navigator.pop(context, _GoalCompletionAction.purchase),
              child: Text(text.goalRecordPurchase),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _GoalCompletionAction.archive),
              child: Text(text.goalArchive),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    final id = goal['id'] as String;
    try {
      switch (action) {
        case _GoalCompletionAction.mark:
          await widget.ledger.markGoalReached(id);
        case _GoalCompletionAction.purchase:
          await openLocalFinanceEditor(
            context,
            widget.ledger,
            accounts: [goal],
            kind: 'expense',
          );
        case _GoalCompletionAction.archive:
          await widget.ledger.updateAccount(id, {'archived': true});
      }
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
    }
  }

  double _goalFraction(JournalEntry goal) => _hidden
      ? 0
      : goalRevealFraction(
          goal['balance_minor'] as int,
          goal['goal_target_minor'] as int,
        );

  Widget _goalProgress(JournalEntry goal, AppLocalizations text) {
    final theme = Theme.of(context);
    final currency = goal['currency'] as String;
    final balance = goal['balance_minor'] as int;
    final target = goal['goal_target_minor'] as int;
    final progress = _goalFraction(goal);
    final remainder = BigInt.from(target) - BigInt.from(balance);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _money(balance, currency),
                style: theme.textTheme.headlineSmall,
              ),
            ),
            if (!_hidden)
              Text(
                NumberFormat.percentPattern(
                  Localizations.localeOf(context).toLanguageTag(),
                ).format(progress),
                style: theme.textTheme.headlineSmall,
              ),
          ],
        ),
        if (!_hidden) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: progress,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          text.goalRemaining,
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        Text(
          _exactMoney(remainder.isNegative ? BigInt.zero : remainder, currency),
        ),
      ],
    );
  }

  Widget _sectionHeading(
    String title,
    IconData icon,
    String tooltip,
    VoidCallback action,
  ) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      ),
      IconButton(onPressed: action, icon: Icon(icon), tooltip: tooltip),
    ],
  );

  Widget _flow(String label, BigInt amount, String currency, bool income) {
    final theme = Theme.of(context);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              income ? Icons.south_west : Icons.north_east,
              size: 16,
              color: income ? snapPositive(theme.brightness) : null,
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _exactMoney(amount, currency),
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _money(int amount, String currency) =>
      _exactMoney(BigInt.from(amount), currency);

  String _exactMoney(BigInt amount, String currency) => _hidden
      ? '•••• $currency'
      : formatExactMoney(
          amount,
          currency,
          Localizations.localeOf(context).toLanguageTag(),
        );
}
