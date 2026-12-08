import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'analytics_page.dart';
import 'debt.dart';
import 'debts_page.dart';
import 'finance_categories.dart';
import 'finance_category_chart.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'membership.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';
import 'payments_page.dart';
import 'planned_payment.dart';

enum LocalSection { home, history, goals }

class LocalFinances extends StatefulWidget {
  const LocalFinances({
    super.key,
    required this.ledger,
    this.membership,
    required this.section,
    required this.onHistory,
    required this.onPreferences,
    required this.hideAmounts,
    required this.onToggleAmounts,
  });

  final LocalLedger ledger;
  final MembershipAccess? membership;
  final LocalSection section;
  final VoidCallback onHistory;
  final VoidCallback onPreferences;
  final bool hideAmounts;
  final VoidCallback onToggleAmounts;

  @override
  State<LocalFinances> createState() => _LocalFinancesState();
}

Future<void> openLocalQuickAdd(BuildContext context, LocalLedger ledger) async {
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
  final options = {
    if (accounts.isEmpty) 'account': (Icons.add_card, text.financeAddAccount),
    if (accounts.isNotEmpty) ...{
      'expense': (Icons.arrow_upward, kinds['expense']!),
      'income': (Icons.arrow_downward, kinds['income']!),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Text(
              text.quickAdd,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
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

  @override
  void initState() {
    super.initState();
    widget.ledger.addListener(_reload);
  }

  @override
  void dispose() {
    widget.ledger.removeListener(_reload);
    super.dispose();
  }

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
        final operations = _ordered(snapshot.data?.operations ?? []);
        final section = widget.section;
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
                  IconButton(
                    tooltip: text.preferences,
                    onPressed: widget.onPreferences,
                    icon: const Icon(Icons.account_circle_outlined),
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
                  operations,
                  snapshot.data?.payments ?? [],
                  snapshot.data?.debts ?? [],
                  text,
                ),
                LocalSection.history => _history(accounts, operations, text),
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
    AppLocalizations text,
  ) {
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final activeTotals = <String, BigInt>{};
    for (final row in _active(accounts)) {
      if (row['include_in_balance'] != true) continue;
      final currency = row['currency'] as String;
      activeTotals[currency] =
          (activeTotals[currency] ?? BigInt.zero) +
          BigInt.from(row['balance_minor'] as int);
    }
    final now = DateTime.now();
    final budgets = monthBudget(
      accounts: accounts,
      payments: payments,
      debts: debts,
      today: now,
    );
    final cashFlow = MonthlyActivity(accounts, operations, now).totals;
    final activeAccounts = _active(accounts);
    return [
      if (activeAccounts.isEmpty)
        FinanceEmptyState(
          icon: Icons.account_balance_wallet_outlined,
          title: text.firstAccountTitle,
          description: text.firstAccountDescription,
          actionLabel: text.financeAddAccount,
          onAction: () => _account(),
        )
      else
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(text.totalBalance)),
                    IconButton(
                      tooltip: _hidden ? text.showAmounts : text.hideAmounts,
                      onPressed: widget.onToggleAmounts,
                      icon: Icon(
                        _hidden
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ],
                ),
                if (activeTotals.isEmpty)
                  Text('—', style: theme.textTheme.displaySmall),
                for (final total in activeTotals.entries)
                  Text(
                    _hidden
                        ? '•••• ${total.key}'
                        : formatExactMoney(total.value, total.key, locale),
                    style: theme.textTheme.displaySmall,
                  ),
              ],
            ),
          ),
        ),
      if (budgets.isNotEmpty) ...[
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              for (final item in budgets.entries)
                ListTile(
                  leading: const Icon(Icons.calendar_today_outlined),
                  title: Text(text.dailyBudget),
                  subtitle: Text(
                    [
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
                  ),
                  trailing: Text(
                    _hidden
                        ? '•••• ${item.key}'
                        : formatExactMoney(item.value.daily, item.key, locale),
                    style: TextStyle(
                      color: !_hidden && item.value.free.isNegative
                          ? theme.colorScheme.error
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.event_note_outlined),
          title: Text(text.plannedPayments),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  PaymentsPage(ledger: widget.ledger, hideAmounts: _hidden),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.request_quote_outlined),
          title: Text(text.debtsTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  DebtsPage(ledger: widget.ledger, hideAmounts: _hidden),
            ),
          ),
        ),
      ),
      if (activeAccounts.isNotEmpty) ...[
        const SizedBox(height: 20),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(text.thisMonth, style: theme.textTheme.titleLarge),
          trailing: TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AnalyticsPage(
                  ledger: widget.ledger,
                  hideAmounts: _hidden,
                  membership: widget.membership,
                ),
              ),
            ),
            child: Text(text.analyticsTitle),
          ),
        ),
        const SizedBox(height: 8),
        if (operations.isEmpty)
          FinanceEmptyState(
            icon: Icons.receipt_long_outlined,
            title: text.firstTransactionTitle,
            description: text.firstTransactionDescription,
            actionLabel: text.quickAdd,
            onAction: () => openLocalQuickAdd(context, widget.ledger),
          ),
        for (final flow in cashFlow.entries) ...[
          Card(
            child: Row(
              children: [
                Expanded(
                  child: _flow(
                    text.financeIncome,
                    flow.value.income,
                    flow.key,
                    true,
                  ),
                ),
                Expanded(
                  child: _flow(
                    text.financeExpense,
                    flow.value.expenses,
                    flow.key,
                    false,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
      if (accounts.isNotEmpty) ...[
        const SizedBox(height: 16),
        _sectionHeading(
          text.accountList,
          Icons.add,
          text.financeAddAccount,
          () => _account(),
        ),
        Card(
          child: Column(
            children: [
              for (final row in accounts)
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
      if (operations.isNotEmpty) ...[
        const SizedBox(height: 16),
        _sectionHeading(
          text.recentOperations,
          Icons.chevron_right,
          text.history,
          widget.onHistory,
        ),
        ..._history(accounts, operations.take(3).toList(), text),
      ],
    ];
  }

  List<Widget> _history(
    List<JournalEntry> accounts,
    List<JournalEntry> operations,
    AppLocalizations text,
  ) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dateFormat = DateFormat.yMMMd(locale);
    final byId = {for (final row in accounts) row['id']: row};
    final kinds = {
      ...operationKinds(text),
      'debt_in': text.debtPrincipalIn,
      'debt_out': text.debtPrincipalOut,
      'debt_cost_in': text.debtCostIn,
      'debt_cost_out': text.debtCostOut,
    };
    if (operations.isEmpty) {
      final needsAccount = _active(accounts).isEmpty;
      return [
        FinanceEmptyState(
          icon: Icons.receipt_long_outlined,
          title: text.firstTransactionTitle,
          description: needsAccount
              ? text.firstAccountDescription
              : text.firstTransactionDescription,
          actionLabel: needsAccount ? text.financeAddAccount : text.quickAdd,
          onAction: needsAccount
              ? () => _account()
              : () => openLocalQuickAdd(context, widget.ledger),
        ),
      ];
    }
    return [
      Card(
        child: Column(
          children: [
            for (final entry in operations)
              ListTile(
                leading: Icon(switch (entry['kind']) {
                  'income' ||
                  'debt_in' ||
                  'debt_cost_in' => Icons.arrow_downward,
                  'expense' ||
                  'debt_out' ||
                  'debt_cost_out' => Icons.arrow_upward,
                  _ => Icons.swap_horiz,
                }),
                title: Text(entry['note'] as String? ?? kinds[entry['kind']]!),
                subtitle: Text(
                  [
                    if (entry['note'] != null) kinds[entry['kind']]!,
                    if (activityCategory(entry) != 'none')
                      categoryLabel(activityCategory(entry), text),
                    if (entry['interest_minor'] case final int interest
                        when interest > 0)
                      '${text.debtInterest}: ${_money(interest, byId[entry['account_id']]!['currency'] as String)}',
                    if (entry['fee_minor'] case final int fee when fee > 0)
                      '${text.debtFee}: ${_money(fee, byId[entry['account_id']]!['currency'] as String)}',
                    byId[entry['account_id']]!['name'] as String,
                    if (entry['destination_id'] != null)
                      byId[entry['destination_id']]!['name'] as String,
                    dateFormat.format(
                      DateTime.parse(entry['occurred_at'] as String).toLocal(),
                    ),
                  ].join(' · '),
                ),
                onTap: categoriesFor(entry['kind'] as String).isEmpty
                    ? null
                    : () => _editCategory(entry, text),
                trailing: Text(
                  _money(
                    (const {
                              'expense',
                              'debt_out',
                              'debt_cost_out',
                            }.contains(entry['kind'])
                            ? -1
                            : 1) *
                        (entry['amount_minor'] as int),
                    byId[entry['account_id']]!['currency'] as String,
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Future<void> _editCategory(JournalEntry entry, AppLocalizations text) async {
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
                selected: entry['category'] == choice,
                onTap: () => Navigator.pop(context, choice),
              ),
          ],
        ),
      ),
    );
    if (!mounted || category == null) return;
    try {
      await widget.ledger.categorize(
        entry['client_id'] as String,
        category == 'none' ? null : category,
      );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      }
    }
  }

  List<Widget> _goals(List<JournalEntry> accounts, AppLocalizations text) {
    final goals = accounts.where((row) => row['goal_target_minor'] != null);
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
      for (final goal in goals) ...[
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
                Text(
                  '${_money(goal['balance_minor'] as int, goal['currency'] as String)} / '
                  '${_money(goal['goal_target_minor'] as int, goal['currency'] as String)}',
                ),
                const SizedBox(height: 10),
                if (!_hidden)
                  LinearProgressIndicator(
                    value:
                        ((goal['balance_minor'] as int) /
                                (goal['goal_target_minor'] as int))
                            .clamp(0, 1)
                            .toDouble(),
                  ),
                if (goal['archived'] == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(text.financeArchived),
                  )
                else if (_active(accounts).any(
                  (row) =>
                      row['id'] != goal['id'] &&
                      row['currency'] == goal['currency'],
                ))
                  TextButton(
                    onPressed: () => openLocalFinanceEditor(
                      context,
                      widget.ledger,
                      accounts: _active(accounts),
                      kind: 'transfer',
                      destination: goal['id'] as String,
                    ),
                    child: Text(text.fundGoal),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      OutlinedButton.icon(
        onPressed: () => _account(goal: true),
        icon: const Icon(Icons.add),
        label: Text(text.addGoal),
      ),
    ];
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

  Widget _flow(String label, BigInt amount, String currency, bool income) =>
      Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            Text(
              _exactMoney(amount, currency),
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: income
                    ? (Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF75BC97)
                          : const Color(0xFF2A7950))
                    : null,
              ),
            ),
          ],
        ),
      );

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
