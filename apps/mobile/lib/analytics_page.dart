import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_analytics_page.dart';
import 'finance_category_chart.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart';
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'membership.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
    this.membership,
  });

  final LocalLedger ledger;
  final bool hideAmounts;
  final MembershipAccess? membership;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  late Future<LedgerSnapshot?> _snapshot = widget.ledger.read();
  String? _currency;
  String? _category;

  void _reload() {
    final snapshot = widget.ledger.read();
    setState(() {
      _snapshot = snapshot;
    });
  }

  Future<void> _addEntry(
    List<JournalEntry> accounts, {
    String kind = 'expense',
  }) async {
    final changed = await openLocalFinanceEditor(
      context,
      widget.ledger,
      account: accounts.isEmpty,
      accounts: accounts,
      kind: kind,
    );
    if (changed == true && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    const advancedPreview =
        developerFullAccess ||
        (!kReleaseMode && bool.fromEnvironment('SNAP_ADVANCED_PREVIEW'));
    final membership = widget.membership;
    Widget page() => Scaffold(
      appBar: AppBar(title: Text(text.analyticsTitle)),
      body: FutureBuilder<LedgerSnapshot?>(
        future: _snapshot,
        builder: (context, result) {
          if (result.connectionState == ConnectionState.waiting) {
            return const LinearProgressIndicator();
          }
          if (result.hasError) {
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: Text(text.financeRefresh),
              ),
            );
          }
          final snapshot = result.data;
          final accounts = (snapshot?.accounts ?? [])
              .where((account) => account['archived'] != true)
              .toList();
          final needsAccount = accounts.isEmpty;
          final period = DateFormat.yMMMM(locale).format(now);

          final activity = MonthlyActivity(
            snapshot?.accounts ?? [],
            snapshot?.operations ?? [],
            now,
          );
          final currencies = activity.totals.keys.toList()..sort();
          final advanced =
              (!advancedPreview && membership?.plus != true) || snapshot == null
              ? null
              : TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) {
                        final report = AdvancedAnalyticsPage(
                          snapshot: snapshot,
                          hideAmounts: widget.hideAmounts,
                        );
                        if (advancedPreview || membership == null) {
                          return report;
                        }
                        return ListenableBuilder(
                          listenable: membership,
                          builder: (context, _) => membership.plus
                              ? report
                              : Scaffold(
                                  appBar: AppBar(
                                    title: Text(text.advancedAnalytics),
                                  ),
                                  body: Center(
                                    child: Text(text.plusStatusUnavailable),
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                  child: Text(text.advancedAnalytics),
                );
          if (currencies.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(period, style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                FinanceEmptyState(
                  icon: needsAccount
                      ? Icons.account_balance_wallet_outlined
                      : Icons.donut_large_outlined,
                  title: needsAccount
                      ? text.firstAccountTitle
                      : text.firstTransactionTitle,
                  description: needsAccount
                      ? text.analyticsNeedsAccount
                      : text.analyticsEmpty,
                  actionLabel: needsAccount
                      ? text.financeAddAccount
                      : text.recordExpense,
                  onAction: () => _addEntry(accounts),
                  secondaryAction: needsAccount
                      ? null
                      : TextButton(
                          onPressed: () => _addEntry(accounts, kind: 'income'),
                          child: Text(text.recordIncome),
                        ),
                ),
                ?advanced,
              ],
            );
          }
          final currency = currencies.contains(_currency)
              ? _currency!
              : currencies.first;
          final totals = activity.totals[currency]!;
          final groups = activity.expenses[currency] ?? {};
          final summaries =
              [
                for (final group in groups.entries)
                  (
                    category: group.key,
                    amount: group.value.fold(
                      BigInt.zero,
                      (sum, entry) =>
                          sum + BigInt.from(entry['amount_minor'] as int),
                    ),
                  ),
              ]..sort((a, b) {
                final amount = b.amount.compareTo(a.amount);
                return amount == 0 ? a.category.compareTo(b.category) : amount;
              });
          final selected = summaries.indexWhere(
            (row) => row.category == _category,
          );
          final colors = List.generate(summaries.length, (index) {
            final blend = (index % 8) * 0.085;
            return Color.lerp(
              theme.colorScheme.onSurface,
              theme.colorScheme.surface,
              blend,
            )!;
          });
          final percent = NumberFormat.decimalPercentPattern(
            locale: locale,
            decimalDigits: 1,
          );
          double share(BigInt amount) =>
              amount.toDouble() / totals.expenses.toDouble();
          String money(BigInt amount) => widget.hideAmounts
              ? '•••• $currency'
              : formatExactMoney(amount, currency, locale);

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      DateFormat.yMMMM(locale).format(now),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (currencies.length > 1)
                    DropdownButton<String>(
                      value: currency,
                      onChanged: (value) => setState(() {
                        _currency = value;
                        _category = null;
                      }),
                      items: [
                        for (final code in currencies)
                          DropdownMenuItem(value: code, child: Text(code)),
                      ],
                    ),
                ],
              ),
              ?advanced,
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      title: Text(text.financeIncome),
                      trailing: Text(money(totals.income)),
                    ),
                    ListTile(
                      title: Text(text.financeExpense),
                      trailing: Text(money(totals.expenses)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (summaries.isEmpty)
                FinanceEmptyState(
                  icon: Icons.donut_large_outlined,
                  title: text.analyticsFirstExpense,
                  description: text.analyticsNoExpenses,
                  actionLabel: needsAccount
                      ? text.financeAddAccount
                      : text.recordExpense,
                  onAction: () => _addEntry(
                    accounts
                            .where((account) => account['currency'] == currency)
                            .isEmpty
                        ? accounts
                        : accounts
                              .where(
                                (account) => account['currency'] == currency,
                              )
                              .toList(),
                  ),
                )
              else ...[
                if (!widget.hideAmounts)
                  Center(
                    child: Semantics(
                      image: true,
                      label: text.analyticsExpenseChart,
                      child: SizedBox.square(
                        dimension: 180,
                        child: CustomPaint(
                          painter: CategoryRing(
                            fractions: [
                              for (final row in summaries) share(row.amount),
                            ],
                            colors: colors,
                            surface: theme.scaffoldBackgroundColor,
                            selected: selected,
                          ),
                          child: Center(
                            child: Text(
                              selected < 0
                                  ? money(totals.expenses)
                                  : percent.format(
                                      share(summaries[selected].amount),
                                    ),
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                for (final (index, row) in summaries.indexed)
                  ListTile(
                    selected: selected == index,
                    leading: Icon(Icons.circle, size: 12, color: colors[index]),
                    title: Text(categoryLabel(row.category, text)),
                    subtitle: widget.hideAmounts
                        ? null
                        : Text(percent.format(share(row.amount))),
                    trailing: Text(money(row.amount)),
                    onTap: () => setState(
                      () => _category = selected == index ? null : row.category,
                    ),
                  ),
                if (selected >= 0) ...[
                  const SizedBox(height: 12),
                  Text(text.historyTitle, style: theme.textTheme.titleLarge),
                  for (final entry
                      in [...groups[_category]!]..sort(
                        (a, b) => (b['occurred_at'] as String).compareTo(
                          a['occurred_at'] as String,
                        ),
                      ))
                    ListTile(
                      title: Text(
                        entry['note'] as String? ??
                            categoryLabel(_category!, text),
                      ),
                      subtitle: Text(
                        DateFormat.yMMMd(locale).format(
                          DateTime.parse(entry['occurred_at'] as String)
                              .toLocal(),
                        ),
                      ),
                      trailing: Text(
                        money(BigInt.from(entry['amount_minor'] as int)),
                      ),
                    ),
                ],
              ],
            ],
          );
        },
      ),
    );
    return membership == null
        ? page()
        : ListenableBuilder(
            listenable: membership,
            builder: (context, _) => page(),
          );
  }
}
