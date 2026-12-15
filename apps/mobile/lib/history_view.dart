import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'device_sync.dart';
import 'finance_categories.dart';
import 'finance_category_chart.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart';
import 'history_query.dart';
import 'l10n/app_localizations.dart';
import 'monthly_activity.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';

String historyKindName(String kind, AppLocalizations text) => switch (kind) {
  'income' => text.financeIncome,
  'expense' => text.financeExpense,
  'refund' => text.historyRefund,
  'transfer' => text.financeTransfer,
  'exchange' => text.financeExchange,
  'debt_in' => text.debtPrincipalIn,
  'debt_out' => text.debtPrincipalOut,
  'debt_cost_in' => text.debtCostIn,
  'debt_cost_out' => text.debtCostOut,
  _ => text.historyDetails,
};

enum HistoryAction { edit, repeat, delete, category, schedule, refund }

class HistoryView extends StatelessWidget {
  const HistoryView({
    super.key,
    required this.accounts,
    required this.operations,
    required this.query,
    required this.search,
    required this.onQuery,
    required this.hideAmounts,
    required this.onToggleAmounts,
    required this.onAction,
    this.onCategorizeMany,
    this.deviceSync,
  });

  final List<JournalEntry> accounts;
  final List<JournalEntry> operations;
  final HistoryQuery query;
  final TextEditingController search;
  final ValueChanged<HistoryQuery> onQuery;
  final bool hideAmounts;
  final VoidCallback onToggleAmounts;
  final Future<void> Function(HistoryAction, JournalEntry) onAction;
  final Future<void> Function(List<JournalEntry>)? onCategorizeMany;
  final DeviceSync? deviceSync;

  Future<void> _selectForCategories(
    BuildContext context,
    List<JournalEntry> entries,
    Map<Object?, JournalEntry> accounts,
    String locale,
    AppLocalizations text,
  ) async {
    final checked = <JournalEntry>{};
    final selection = await showModalBottomSheet<List<JournalEntry>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SafeArea(
          top: false,
          child: FractionallySizedBox(
            heightFactor: 0.8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    text.historyBulkCategories,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: entries.length,
                    itemBuilder: (_, index) {
                      final row = entries[index];
                      final kind = row['kind'] as String;
                      final label = historyKindName(kind, text);
                      return CheckboxListTile(
                        title: Text(
                          (row['name'] ?? row['note'] ?? row['memo'] ?? label)
                              as String,
                        ),
                        subtitle: Text(
                          '$label · ${_entryMoney(row, 'amount_minor', accounts[row['account_id']], locale)}',
                        ),
                        value: checked.contains(row),
                        onChanged:
                            checked.isNotEmpty && checked.first['kind'] != kind
                            ? null
                            : (enabled) => setState(() {
                                if (enabled == true) {
                                  checked.add(row);
                                } else {
                                  checked.remove(row);
                                }
                              }),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton(
                    onPressed: checked.length < 2
                        ? null
                        : () => Navigator.pop(context, checked.toList()),
                    child: Text(text.historyEditCategory),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (context.mounted && selection != null) {
      await onCategorizeMany?.call(selection);
    }
  }

  Future<void> _showFilters(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final updated = await showModalBottomSheet<HistoryQuery>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _HistoryFilters(
        accounts: accounts,
        operations: operations,
        query: query,
      ),
    );
    if (context.mounted && updated != null) onQuery(updated);
  }

  Future<void> _showDetails(
    BuildContext context,
    JournalEntry entry,
    JournalEntry? source,
    JournalEntry? destination,
  ) async {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final kind = entry['kind'] as String;
    final date = DateTime.parse(entry['occurred_at'] as String).toLocal();
    final category = activityCategory(entry);
    final showEmptyFields = kind == 'income' || kind == 'expense';
    final name = (entry['name'] as String?)?.trim() ?? '';
    final tags = (entry['tags'] is List ? entry['tags'] as List : const [])
        .whereType<String>()
        .join(' · ');
    final note = (entry['note'] ?? entry['memo']) as String?;
    final linked = operations.where(
      (row) =>
          (row['kind'] == 'refund' && row['refund_of'] == entry['client_id']) ||
          (entry['kind'] == 'refund' && row['client_id'] == entry['refund_of']),
    );
    final action = await showModalBottomSheet<Object>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              historyKindName(kind, text),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            ListTile(
              title: Text(text.financeAmount),
              trailing: Text(
                _entryMoney(entry, 'amount_minor', source, locale),
              ),
            ),
            if (source != null)
              ListTile(
                title: Text(text.authAccount),
                subtitle: Text(source['name'] as String),
              ),
            if (destination != null)
              ListTile(
                title: Text(text.financeDestination),
                subtitle: Text(destination['name'] as String),
                trailing: entry['destination_amount_minor'] == null
                    ? null
                    : Text(
                        _entryMoney(
                          entry,
                          'destination_amount_minor',
                          destination,
                          locale,
                        ),
                      ),
              ),
            ListTile(
              title: Text(text.operationDate),
              subtitle: Text(DateFormat.yMMMd(locale).add_jm().format(date)),
            ),
            if (deviceSync case final sync?)
              ListenableBuilder(
                listenable: sync,
                builder: (context, _) => FutureBuilder<OperationSyncStatus>(
                  future: sync.operationStatus(entry),
                  builder: (context, snapshot) => ListTile(
                    title: Text(text.deviceSyncTitle),
                    subtitle: Text(switch (snapshot.data) {
                      OperationSyncStatus.synced => text.deviceSyncStatus(
                        'synced',
                      ),
                      OperationSyncStatus.pending => text.syncPending,
                      OperationSyncStatus.local => text.historyLocalOperation,
                      null => '—',
                    }),
                  ),
                ),
              )
            else
              ListTile(
                title: Text(text.deviceSyncTitle),
                subtitle: Text(text.historyLocalOperation),
              ),
            if (showEmptyFields || category != 'none')
              ListTile(
                title: Text(text.paymentCategory),
                subtitle: Text(categoryLabel(category, text)),
              ),
            if (showEmptyFields || name.isNotEmpty)
              ListTile(
                title: Text(text.operationTitle),
                subtitle: Text(name.isEmpty ? '—' : name),
              ),
            if (note?.isNotEmpty == true)
              ListTile(title: Text(text.operationNote), subtitle: Text(note!)),
            if (showEmptyFields || tags.isNotEmpty)
              ListTile(
                title: Text(text.historyTags),
                subtitle: Text(tags.isEmpty ? '—' : tags),
              ),
            if (entry['interest_minor'] case final int value when value > 0)
              ListTile(
                title: Text(text.debtInterest),
                trailing: Text(
                  _entryMoney(entry, 'interest_minor', source, locale),
                ),
              ),
            if (entry['fee_minor'] case final int value when value > 0)
              ListTile(
                title: Text(text.debtFee),
                trailing: Text(_entryMoney(entry, 'fee_minor', source, locale)),
              ),
            for (final related in linked)
              ListTile(
                leading: const Icon(Icons.link),
                title: Text(
                  kind == 'refund'
                      ? text.historyRefundPurchase
                      : text.historyRefund,
                ),
                subtitle: Text(
                  (related['name'] ??
                          related['note'] ??
                          related['memo'] ??
                          historyKindName(related['kind'] as String, text))
                      as String,
                ),
                trailing: Text(
                  _entryMoney(related, 'amount_minor', source, locale),
                ),
                onTap: () => Navigator.pop(context, related),
              ),
            if (categoriesFor(kind).isNotEmpty)
              OutlinedButton(
                onPressed: () => Navigator.pop(context, HistoryAction.category),
                child: Text(text.historyEditCategory),
              ),
            if (isManualOperation(entry))
              ..._operationActions(text, [
                HistoryAction.edit,
                if (_canRepeat(source, destination)) HistoryAction.repeat,
                if (kind == 'expense' && _canRepeat(source, destination))
                  HistoryAction.schedule,
                if (linked.isEmpty) HistoryAction.delete,
              ]),
            if (kind == 'refund')
              ..._operationActions(text, [HistoryAction.delete]),
            if (source != null && refundableAmount(entry, operations) > 0)
              ..._operationActions(text, [HistoryAction.refund]),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action is HistoryAction) {
      await onAction(action, entry);
    } else if (action is JournalEntry) {
      await _showDetails(context, action, source, null);
    }
  }

  bool _canRepeat(JournalEntry? source, JournalEntry? destination) =>
      source != null &&
      source['archived'] != true &&
      destination?['archived'] != true;

  List<Widget> _operationActions(
    AppLocalizations text,
    List<HistoryAction> actions,
  ) => [
    for (final action in actions)
      Builder(
        builder: (context) {
          final (icon, label) = switch (action) {
            HistoryAction.edit => (Icons.edit_outlined, text.historyEdit),
            HistoryAction.repeat => (Icons.replay, text.historyRepeat),
            HistoryAction.delete => (Icons.delete_outline, text.historyDelete),
            HistoryAction.schedule => (
              Icons.event_repeat_outlined,
              text.historySchedulePayment,
            ),
            HistoryAction.refund => (
              Icons.assignment_return_outlined,
              text.historyAddRefund,
            ),
            HistoryAction.category => (
              Icons.label_outline,
              text.historyEditCategory,
            ),
          };
          return ListTile(
            leading: Icon(icon),
            title: Text(label),
            onTap: () => Navigator.pop(context, action),
          );
        },
      ),
  ];

  Future<void> _swipe(
    BuildContext context,
    DismissDirection direction,
    JournalEntry entry,
  ) async {
    if (direction == DismissDirection.startToEnd) {
      await onAction(HistoryAction.repeat, entry);
      return;
    }
    final text = AppLocalizations.of(context)!;
    final action = await showModalBottomSheet<HistoryAction>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _operationActions(text, [
            HistoryAction.edit,
            if (!operations.any(
              (row) => row['refund_of'] == entry['client_id'],
            ))
              HistoryAction.delete,
          ]),
        ),
      ),
    );
    if (context.mounted && action != null) await onAction(action, entry);
  }

  String _entryMoney(
    JournalEntry entry,
    String field,
    JournalEntry? account,
    String locale, {
    bool signed = false,
  }) {
    final currency = account?['currency'] as String?;
    final amount = entry[field] as int?;
    if (currency == null || amount == null) return '—';
    if (hideAmounts) return '•••• $currency';
    final out = const {
      'expense',
      'debt_out',
      'debt_cost_out',
    }.contains(entry['kind']);
    return formatMoney(signed && out ? -amount : amount, currency, locale);
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final accountsById = {for (final row in accounts) row['id']: row};
    final sections = queryHistory(
      operations,
      accountsById,
      query,
      categoryName: (key) => categoryLabel(key, text),
      kindName: (key) => historyKindName(key, text),
      searchAmounts: !hideAmounts,
      locale: locale,
    );
    final categorizable = [
      for (final section in sections)
        for (final row in section.entries)
          if (categoriesFor(row['kind'] as String).isNotEmpty) row,
    ];
    final hasBulkSelection =
        onCategorizeMany != null &&
        const ['income', 'expense'].any(
          (kind) =>
              categorizable.where((row) => row['kind'] == kind).length > 1,
        );
    final rows = <({HistoryDay? day, JournalEntry? entry})>[
      for (final section in sections) ...[
        (day: section, entry: null),
        for (final entry in section.entries) (day: null, entry: entry),
      ],
    ];
    return CustomScrollView(
      key: const PageStorageKey('transaction-history'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          sliver: SliverList.list(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      text.historyTitle,
                      style: theme.textTheme.headlineMedium,
                    ),
                  ),
                  if (hasBulkSelection)
                    IconButton(
                      tooltip: text.historyBulkCategories,
                      icon: const Icon(Icons.checklist),
                      onPressed: () => _selectForCategories(
                        context,
                        categorizable,
                        accountsById,
                        locale,
                        text,
                      ),
                    ),
                  IconButton(
                    tooltip: hideAmounts ? text.showAmounts : text.hideAmounts,
                    onPressed: onToggleAmounts,
                    icon: Icon(
                      hideAmounts
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: search,
                      decoration: InputDecoration(
                        labelText: text.historySearch,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: query.search.isEmpty
                            ? null
                            : IconButton(
                                tooltip: text.historyClearSearch,
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  search.clear();
                                  onQuery(query.changeTab(search: ''));
                                },
                              ),
                      ),
                      onChanged: (value) =>
                          onQuery(query.changeTab(search: value)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: text.historyFilters,
                    isSelected: query.hasFilters,
                    icon: const Icon(Icons.tune),
                    selectedIcon: const Icon(Icons.filter_alt),
                    onPressed: () => _showFilters(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (kind, label) in [
                      (HistoryKind.all, text.historyAll),
                      (HistoryKind.income, text.historyIncome),
                      (HistoryKind.expense, text.historyExpenses),
                      (HistoryKind.transfer, text.historyTransfers),
                    ])
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: kind == query.kind,
                          onSelected: (_) =>
                              onQuery(query.changeTab(kind: kind)),
                        ),
                      ),
                  ],
                ),
              ),
              if (rows.isEmpty)
                FinanceEmptyState(
                  icon: Icons.search_off,
                  title: text.historyNoResults,
                  description: text.historyTryFilters,
                  actionLabel: text.historyReset,
                  onAction: () {
                    search.clear();
                    onQuery(const HistoryQuery());
                  },
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row.day case final day?) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    header: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat.yMMMd(locale).format(day.date),
                          style: theme.textTheme.titleMedium,
                        ),
                        if (day.expenses.isNotEmpty)
                          Text(
                            text.historyDayExpenses(
                              day.expenses.entries
                                  .map(
                                    (total) => hideAmounts
                                        ? '•••• ${total.key}'
                                        : formatExactMoney(
                                            total.value,
                                            total.key,
                                            locale,
                                          ),
                                  )
                                  .join(' · '),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              }
              final entry = row.entry!;
              final kind = entry['kind'] as String;
              final source = accountsById[entry['account_id']];
              final destination = accountsById[entry['destination_id']];
              final category = activityCategory(entry);
              final tile = Card(
                child: ListTile(
                  leading: Icon(switch (kind) {
                    'income' ||
                    'refund' ||
                    'debt_in' ||
                    'debt_cost_in' => Icons.arrow_downward,
                    'expense' ||
                    'debt_out' ||
                    'debt_cost_out' => Icons.arrow_upward,
                    _ => Icons.swap_horiz,
                  }),
                  title: Text(
                    entry['name'] as String? ??
                        entry['note'] as String? ??
                        entry['memo'] as String? ??
                        historyKindName(kind, text),
                  ),
                  subtitle: Text(
                    [
                      historyKindName(kind, text),
                      if (category != 'none') categoryLabel(category, text),
                      if (source != null) source['name'] as String,
                      if (destination != null) destination['name'] as String,
                    ].join(' · '),
                  ),
                  trailing: Text(
                    _entryMoney(
                      entry,
                      'amount_minor',
                      source,
                      locale,
                      signed: true,
                    ),
                  ),
                  onTap: () =>
                      _showDetails(context, entry, source, destination),
                ),
              );
              if (!isManualOperation(entry)) return tile;
              return Dismissible(
                key: ValueKey(entry['client_id']),
                direction: _canRepeat(source, destination)
                    ? DismissDirection.horizontal
                    : DismissDirection.endToStart,
                background: const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Icon(Icons.replay),
                  ),
                ),
                secondaryBackground: const Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Icon(Icons.more_horiz),
                  ),
                ),
                confirmDismiss: (direction) async {
                  await _swipe(context, direction, entry);
                  return false;
                },
                child: tile,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _HistoryFilters extends StatefulWidget {
  const _HistoryFilters({
    required this.accounts,
    required this.operations,
    required this.query,
  });

  final List<JournalEntry> accounts;
  final List<JournalEntry> operations;
  final HistoryQuery query;

  @override
  State<_HistoryFilters> createState() => _HistoryFiltersState();
}

class _HistoryFiltersState extends State<_HistoryFilters> {
  late String _account = widget.query.account ?? '';
  late String _currency = widget.query.currency ?? '';
  late String _category = widget.query.category ?? '';
  late bool _newest = widget.query.newestFirst;
  late DateTimeRange? _range =
      widget.query.from != null && widget.query.through != null
      ? DateTimeRange(start: widget.query.from!, end: widget.query.through!)
      : null;

  Future<void> _chooseDates() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: today,
      initialDateRange: _range,
    );
    if (mounted && selected != null) setState(() => _range = selected);
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final date = DateFormat.yMMMd(locale);
    final accounts = {
      for (final account in widget.accounts)
        account['id'] as String: account['name'] as String,
    };
    final codes =
        widget.accounts
            .map((account) => account['currency'] as String)
            .toSet()
            .toList()
          ..sort();
    final categories = widget.operations.map(activityCategory).toSet().toList()
      ..sort(
        (a, b) => categoryLabel(a, text).compareTo(categoryLabel(b, text)),
      );
    DropdownButtonFormField<String> dropdown(
      String label,
      String value,
      Map<String, String> options,
      ValueChanged<String> onChanged,
    ) => DropdownButtonFormField(
      key: ValueKey((label, value)),
      initialValue: options.containsKey(value) ? value : '',
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: '', child: Text(text.historyAny)),
        for (final item in options.entries)
          DropdownMenuItem(value: item.key, child: Text(item.value)),
      ],
      onChanged: (value) => setState(() => onChanged(value!)),
    );

    return SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text(
            text.historyFilters,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          dropdown(
            text.authAccount,
            _account,
            accounts,
            (value) => _account = value,
          ),
          dropdown(text.setupCurrencies, _currency, {
            for (final code in codes) code: code,
          }, (value) => _currency = value),
          dropdown(text.paymentCategory, _category, {
            for (final category in categories)
              category: categoryLabel(category, text),
          }, (value) => _category = value),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(text.analyticsPeriod),
            subtitle: Text(
              _range == null
                  ? text.analyticsPeriodLabel('all')
                  : '${date.format(_range!.start)} – ${date.format(_range!.end)}',
            ),
            trailing: _range == null
                ? const Icon(Icons.calendar_today_outlined)
                : IconButton(
                    tooltip: text.historyReset,
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => _range = null),
                  ),
            onTap: _chooseDates,
          ),
          DropdownButtonFormField<bool>(
            initialValue: _newest,
            decoration: InputDecoration(labelText: text.historySort),
            items: [
              DropdownMenuItem(value: true, child: Text(text.historyNewest)),
              DropdownMenuItem(value: false, child: Text(text.historyOldest)),
            ],
            onChanged: (value) => setState(() => _newest = value!),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              HistoryQuery(
                search: widget.query.search,
                kind: widget.query.kind,
                account: accounts.containsKey(_account) ? _account : null,
                currency: codes.contains(_currency) ? _currency : null,
                category: categories.contains(_category) ? _category : null,
                from: _range?.start,
                through: _range?.end,
                newestFirst: _newest,
              ),
            ),
            child: Text(text.historyApply),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              HistoryQuery(
                search: widget.query.search,
                kind: widget.query.kind,
              ),
            ),
            child: Text(text.historyReset),
          ),
        ],
      ),
    );
  }
}
