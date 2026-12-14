import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_activity.dart';
import 'finance_category_chart.dart';
import 'finance_page.dart';
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';

class AdvancedAnalyticsPage extends StatefulWidget {
  const AdvancedAnalyticsPage({
    super.key,
    required this.snapshot,
    required this.hideAmounts,
  });

  final LedgerSnapshot snapshot;
  final bool hideAmounts;

  @override
  State<AdvancedAnalyticsPage> createState() => _AdvancedAnalyticsPageState();
}

class _AdvancedAnalyticsPageState extends State<AdvancedAnalyticsPage> {
  ActivityPeriod _period = ActivityPeriod.month;
  ActivityWindow? _custom;
  String? _currency;
  String? _account;
  bool? _cashOnly;
  bool _showIncome = false;
  DateTime? _day;
  String? _category;

  Future<void> _periodChanged(ActivityPeriod? period, DateTime now) async {
    if (period == null) return;
    if (period == ActivityPeriod.custom) {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: now,
      );
      if (!mounted || range == null) return;
      _custom = (from: range.start, through: range.end);
    }
    setState(() {
      _period = period;
      _day = null;
      _category = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final now = DateTime.now();
    final snapshot = widget.snapshot;
    final codes =
        snapshot.accounts
            .map((row) => row['currency'] as String)
            .toSet()
            .toList()
          ..sort();
    if (codes.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(text.advancedAnalytics)),
        body: Center(child: Text(text.analyticsEmpty)),
      );
    }
    final currency = codes.contains(_currency) ? _currency! : codes.first;
    final accounts = snapshot.accounts.where(
      (row) => row['currency'] == currency,
    );
    final first = snapshot.operations
        .map(
          (row) =>
              DateTime.tryParse(row['occurred_at'] as String? ?? '')?.toLocal(),
        )
        .whereType<DateTime>()
        .fold<DateTime?>(
          null,
          (old, date) => old == null || date.isBefore(old) ? date : old,
        );
    final window = _period == ActivityPeriod.custom
        ? _custom!
        : activityWindow(_period, now, first: first);
    AdvancedActivity report(ActivityWindow period) => AdvancedActivity(
      snapshot,
      period,
      now,
      currency,
      accountId: _account,
      cashOnly: _cashOnly,
    );
    final current = report(window);
    final previous = _period == ActivityPeriod.all
        ? null
        : report(
            previousActivityWindow(
              window,
              month: _period == ActivityPeriod.month,
            ),
          );
    final groups = _showIncome
        ? current.incomeCategories
        : current.expenseCategories;
    final comparison = _showIncome
        ? previous?.incomeCategories
        : previous?.expenseCategories;
    final daily = current.expensesByDay.map(
      (day, entries) => MapEntry(day, AdvancedActivity.total(entries)),
    );
    final previousTotal = previous?.expenses ?? BigInt.zero;
    final groupEntries = groups.entries.toList()
      ..sort(
        (a, b) =>
            AdvancedActivity.total(b.value)
                .compareTo(AdvancedActivity.total(a.value)),
      );
    final groupTotal = _showIncome ? current.income : current.expenses;
    final selected = groupEntries.indexWhere((row) => row.key == _category);
    final groupColors = List.generate(
      groupEntries.length,
      (index) => Color.lerp(
        theme.colorScheme.onSurface,
        theme.colorScheme.surface,
        (index % 8) * 0.085,
      )!,
    );
    final groupPercent = NumberFormat.decimalPercentPattern(
      locale: locale,
      decimalDigits: 1,
    );
    double groupShare(List<JournalEntry> rows) =>
        AdvancedActivity.total(rows).toDouble() / groupTotal.toDouble();

    final displayDate = window.through;
    final last = DateTime(displayDate.year, displayDate.month + 1, 0).day;
    final maximum = daily.values.fold(BigInt.zero, (a, b) => a > b ? a : b);
    final hasContrast = maximum > BigInt.zero && !widget.hideAmounts;
    String money(BigInt amount) => widget.hideAmounts
        ? '•••• $currency'
        : formatExactMoney(amount, currency, locale);
    ListTile measure(String title, BigInt value) =>
        ListTile(title: Text(title), trailing: Text(money(value)));
    return Scaffold(
      appBar: AppBar(title: Text(text.advancedAnalytics)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          DropdownButtonFormField<ActivityPeriod>(
            initialValue: _period,
            decoration: InputDecoration(labelText: text.analyticsPeriod),
            items: [
              for (final period in ActivityPeriod.values)
                DropdownMenuItem(
                  value: period,
                  child: Text(text.analyticsPeriodLabel(period.name)),
                ),
            ],
            onChanged: (period) => _periodChanged(period, now),
          ),
          Text(
            '${dates.format(window.from)} – ${dates.format(window.through)}',
          ),
          if (codes.length > 1)
            DropdownButtonFormField<String>(
              initialValue: currency,
              decoration: InputDecoration(labelText: text.setupCurrencies),
              items: [
                for (final code in codes)
                  DropdownMenuItem(value: code, child: Text(code)),
              ],
              onChanged: (code) => setState(() {
                _currency = code;
                _account = null;
                _day = null;
              }),
            ),
          DropdownButtonFormField<String>(
            key: ValueKey(currency),
            isExpanded: true,
            initialValue: _account ?? '',
            decoration: InputDecoration(labelText: text.authAccount),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(text.analyticsAllAccounts),
              ),
              for (final row in accounts)
                DropdownMenuItem(
                  value: row['id'] as String,
                  child: Text(row['name'] as String),
                ),
            ],
            onChanged: (value) => setState(() {
              _account = value == '' ? null : value;
              _day = null;
            }),
          ),
          DropdownButtonFormField<String>(
            initialValue: _cashOnly == null
                ? 'all'
                : (_cashOnly! ? 'cash' : 'nonCash'),
            items: [
              DropdownMenuItem(
                value: 'all',
                child: Text(text.analyticsAllAccounts),
              ),
              DropdownMenuItem(value: 'cash', child: Text(text.setupCash)),
              DropdownMenuItem(
                value: 'nonCash',
                child: Text(text.analyticsNonCash),
              ),
            ],
            onChanged: (value) => setState(() {
              _cashOnly = value == 'all' ? null : value == 'cash';
              _day = null;
            }),
          ),
          const SizedBox(height: 12),
          Text(text.analyticsCashFlow, style: theme.textTheme.titleLarge),
          measure(text.financeIncome, current.income),
          measure(text.financeExpense, current.expenses),
          if (previous != null)
            measure(text.analyticsPreviousExpenses, previousTotal),
          if (previous != null)
            measure(text.analyticsChange, current.expenses - previousTotal),
          measure(text.analyticsAverage, current.average),
          measure(text.analyticsLargest, current.largest),
          ListTile(
            title: Text(text.analyticsNoSpendDays),
            trailing: Text('${current.noSpendDays}'),
          ),
          if (current.largestWeekday case final weekday?)
            ListTile(
              title: Text(text.analyticsPeakWeekday),
              trailing: Text(
                DateFormat.EEEE(locale).format(DateTime(2024, 1, weekday)),
              ),
            ),
          measure(text.debtInterest, current.interest),
          measure(text.debtFee, current.fees),
          Text(text.analyticsTodayBalances, style: theme.textTheme.titleLarge),
          measure(text.analyticsNetWorth, current.netWorth),
          measure(text.goalsTitle, current.savings),
          measure(text.debtsTitle, current.obligations),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(text.financeExpense)),
              ButtonSegment(value: true, label: Text(text.financeIncome)),
            ],
            selected: {_showIncome},
            onSelectionChanged: (choice) =>
                setState(() => _showIncome = choice.single),
          ),
          if (!widget.hideAmounts && groupTotal > BigInt.zero)
            Center(
              child: SizedBox.square(
                dimension: 176,
                child: CustomPaint(
                  painter: CategoryRing(
                    fractions: [
                      for (final row in groupEntries) groupShare(row.value),
                    ],
                    colors: groupColors,
                    surface: theme.scaffoldBackgroundColor,
                    selected: selected,
                  ),
                  child: Center(
                    child: Text(
                      selected < 0
                          ? money(groupTotal)
                          : groupPercent.format(
                              groupShare(groupEntries[selected].value),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          for (final (index, group) in groupEntries.indexed)
            ListTile(
              selected: selected == index,
              title: Text(categoryLabel(group.key, text)),
              trailing: Text(money(AdvancedActivity.total(group.value))),
              subtitle: comparison == null
                  ? null
                  : Text(
                      '${text.analyticsChange} · ${money(AdvancedActivity.total(group.value) - AdvancedActivity.total(comparison[group.key] ?? []))}',
                    ),
              onTap: () => setState(
                () => _category = selected == index ? null : group.key,
              ),
            ),
          if (selected >= 0)
            for (final row in groupEntries[selected].value)
              ListTile(
                title: Text(
                  row['note'] as String? ??
                      categoryLabel(groupEntries[selected].key, text),
                ),
                subtitle: Text(
                  dates.format(
                    DateTime.parse(row['occurred_at'] as String).toLocal(),
                  ),
                ),
                trailing: Text(money(BigInt.from(row['amount_minor'] as int))),
              ),
          const SizedBox(height: 12),
          Text(
            '${text.analyticsHeatmap} · ${DateFormat.yMMMM(locale).format(displayDate)}',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (var n = 1; n <= last; n++)
                Builder(
                  builder: (context) {
                    final day = DateTime(
                      displayDate.year,
                      displayDate.month,
                      n,
                    );
                    final value = daily[day] ?? BigInt.zero;
                    final ratio = hasContrast
                        ? value.toDouble() / maximum.toDouble()
                        : 0.0;
                    final color = Color.lerp(
                      theme.colorScheme.surface,
                      theme.colorScheme.primary,
                      0.85 * ratio,
                    )!;
                    return Tooltip(
                      message: '${dates.format(day)} · ${money(value)}',
                      child: Material(
                        color: color,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: _day == day
                              ? BorderSide(color: theme.colorScheme.primary)
                              : BorderSide.none,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap:
                              !day.isBefore(window.from) &&
                                  !day.isAfter(window.through)
                              ? () => setState(() => _day = day)
                              : null,
                          child: SizedBox.square(
                            dimension: 44,
                            child: Center(
                              child: Text(
                                '$n',
                                style: TextStyle(
                                  color: ratio > 0.62
                                      ? theme.colorScheme.onPrimary
                                      : theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          if (_day case final day?) ...[
            ListTile(
              title: Text(dates.format(day)),
              trailing: Text(money(daily[day] ?? BigInt.zero)),
            ),
            for (final row in current.expensesByDay[day] ?? [])
              ListTile(
                title: Text(
                  row['note'] as String? ??
                      categoryLabel(activityCategory(row), text),
                ),
                trailing: Text(money(BigInt.from(row['amount_minor'] as int))),
              ),
          ],
          if (!widget.hideAmounts &&
              (current.incomeByDay.isNotEmpty || daily.isNotEmpty)) ...[
            const SizedBox(height: 12),
            Text(text.analyticsCashFlow, style: theme.textTheme.titleLarge),
            _CashFlowBars(
              income: current.incomeByDay,
              expenses: daily,
              text: text,
              money: money,
              dates: dates,
            ),
          ],
        ],
      ),
    );
  }
}

class _CashFlowBars extends StatelessWidget {
  const _CashFlowBars({
    required this.income,
    required this.expenses,
    required this.text,
    required this.money,
    required this.dates,
  });
  final Map<DateTime, BigInt> income;
  final Map<DateTime, BigInt> expenses;
  final AppLocalizations text;
  final String Function(BigInt) money;
  final DateFormat dates;

  @override
  Widget build(BuildContext context) {
    final days = {...income.keys, ...expenses.keys}.toList()..sort();
    final latest = days.skip(math.max(0, days.length - 31));
    final maxValue = [
      ...income.values,
      ...expenses.values,
    ].fold(BigInt.one, (a, b) => a > b ? a : b);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final day in latest)
            Tooltip(
              message:
                  '${dates.format(day)} · ${text.financeIncome} ${money(income[day] ?? BigInt.zero)} · ${text.financeExpense} ${money(expenses[day] ?? BigInt.zero)}',
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (amount, color) in [
                      (income[day] ?? BigInt.zero, const Color(0xFF459C70)),
                      (
                        expenses[day] ?? BigInt.zero,
                        Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ])
                      Container(
                        width: 8,
                        height:
                            1 + 100 * amount.toDouble() / maxValue.toDouble(),
                        color: color,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
