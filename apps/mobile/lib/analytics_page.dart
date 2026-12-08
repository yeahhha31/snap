import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';

String categoryLabel(String key, AppLocalizations text) =>
    key.startsWith('payment/')
    ? text.paymentCategoryLabel(key.substring('payment/'.length))
    : text.ledgerCategoryLabel(key);

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
  });

  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  late Future<LedgerSnapshot?> _snapshot = widget.ledger.read();
  String? _currency;
  String? _category;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    return Scaffold(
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
                onPressed: () {
                  final snapshot = widget.ledger.read();
                  setState(() {
                    _snapshot = snapshot;
                  });
                },
                child: Text(text.financeRefresh),
              ),
            );
          }
          final snapshot = result.data;
          final activity = MonthlyActivity(
            snapshot?.accounts ?? [],
            snapshot?.operations ?? [],
            now,
          );
          final currencies = activity.totals.keys.toList()..sort();
          if (currencies.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Text(text.analyticsEmpty),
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
                Text(text.analyticsNoExpenses)
              else ...[
                if (!widget.hideAmounts)
                  Center(
                    child: Semantics(
                      image: true,
                      label: text.analyticsExpenseChart,
                      child: SizedBox.square(
                        dimension: 180,
                        child: CustomPaint(
                          painter: _ExpenseRing(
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
  }
}

class _ExpenseRing extends CustomPainter {
  const _ExpenseRing({
    required this.fractions,
    required this.colors,
    required this.surface,
    required this.selected,
  });

  final List<double> fractions;
  final List<Color> colors;
  final Color surface;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final arc = (Offset.zero & size).deflate(15);
    var angle = -math.pi / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 19;
    for (final (index, fraction) in fractions.indexed) {
      final sweep = fraction * math.pi * 2;
      final gap = fractions.length == 1 ? 0.0 : math.min(sweep * 0.24, 0.035);
      paint.color = selected < 0 || selected == index
          ? colors[index]
          : Color.lerp(colors[index], surface, 0.62)!;
      canvas.drawArc(arc, angle + gap / 2, sweep - gap, false, paint);
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_ExpenseRing oldDelegate) =>
      selected != oldDelegate.selected ||
      surface != oldDelegate.surface ||
      !listEquals(colors, oldDelegate.colors) ||
      !listEquals(fractions, oldDelegate.fractions);
}
