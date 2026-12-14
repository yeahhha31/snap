import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'daily_budget.dart';
import 'finance_page.dart';
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'planned_payment.dart';

class DailyBudgetPage extends StatefulWidget {
  const DailyBudgetPage({
    super.key,
    required this.settings,
    required this.currencies,
  });

  final DailyBudgetSettings settings;
  final List<String> currencies;

  @override
  State<DailyBudgetPage> createState() => _DailyBudgetPageState();
}

class _DailyBudgetPageState extends State<DailyBudgetPage> {
  final _form = GlobalKey<FormState>();
  late var _mode = widget.settings.mode;
  late var _horizon = widget.settings.horizon;
  late var _end = widget.settings.customEnd;
  late var _reservePercent = widget.settings.reservePercent;
  late final _fixed = {...widget.settings.fixed};

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final end = _end;
    final initial = end == null || end.isBefore(calendarDay(today))
        ? today
        : DateTime(end.year, end.month, end.day);
    final chosen = await showDatePicker(
      context: context,
      firstDate: today,
      initialDate: initial,
      lastDate: DateTime(today.year + 10),
    );
    if (mounted && chosen != null) setState(() => _end = calendarDay(chosen));
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final end = _end;
    return Scaffold(
      appBar: AppBar(title: Text(text.dailyBudgetTitle)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              DropdownButtonFormField<DailyBudgetMode>(
                initialValue: _mode,
                decoration: InputDecoration(labelText: text.dailyBudgetMode),
                items: [
                  for (final mode in DailyBudgetMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(switch (mode) {
                        DailyBudgetMode.automatic => text.dailyAutomatic,
                        DailyBudgetMode.fixed => text.dailyFixed,
                        DailyBudgetMode.economy => text.dailyEconomy,
                      }),
                    ),
                ],
                onChanged: (value) => setState(() => _mode = value ?? _mode),
              ),
              if (_mode == DailyBudgetMode.fixed)
                for (final currency in widget.currencies)
                  TextFormField(
                    key: ValueKey(currency),
                    initialValue: _fixed[currency] == null
                        ? ''
                        : moneyInput(_fixed[currency]!, currency),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: text.dailyFixed,
                      suffixText: currency,
                    ),
                    validator: (value) {
                      if (value?.trim().isEmpty != false) return null;
                      final amount = minorUnits(value!, currency);
                      return amount == null || amount < 0
                          ? text.financeSaveFailed
                          : null;
                    },
                    onSaved: (value) {
                      final amount = minorUnits(value ?? '', currency);
                      if (amount == null) {
                        _fixed.remove(currency);
                      } else {
                        _fixed[currency] = amount;
                      }
                    },
                  ),
              if (_mode == DailyBudgetMode.economy)
                TextFormField(
                  initialValue: _reservePercent.toString(),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: text.dailyReserve,
                    suffixText: '%',
                  ),
                  validator: (value) {
                    final amount = int.tryParse(value ?? '');
                    return amount == null || amount < 0 || amount > 100
                        ? text.financeSaveFailed
                        : null;
                  },
                  onSaved: (value) => _reservePercent = int.parse(value!),
                ),
              DropdownButtonFormField<BudgetHorizon>(
                initialValue: _horizon,
                decoration: InputDecoration(labelText: text.dailyHorizon),
                items: [
                  for (final horizon in BudgetHorizon.values)
                    DropdownMenuItem(
                      value: horizon,
                      child: Text(switch (horizon) {
                        BudgetHorizon.monthEnd => text.toMonthEnd,
                        BudgetHorizon.nextIncome => text.dailyNextIncome,
                        BudgetHorizon.custom => text.dailyCustomEnd,
                      }),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _horizon = value ?? _horizon),
              ),
              if (_horizon == BudgetHorizon.custom)
                ListTile(
                  leading: const Icon(Icons.calendar_today_outlined),
                  title: Text(
                    end == null
                        ? text.dailyCustomEnd
                        : DateFormat.yMMMd(locale).format(end),
                  ),
                  onTap: _pickDate,
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed:
                    _horizon == BudgetHorizon.custom &&
                        (end == null ||
                            end.isBefore(calendarDay(DateTime.now())))
                    ? null
                    : () {
                        if (!_form.currentState!.validate()) return;
                        _form.currentState!.save();
                        Navigator.pop(
                          context,
                          DailyBudgetSettings(
                            mode: _mode,
                            horizon: _horizon,
                            customEnd: _end,
                            fixed: _fixed,
                            reservePercent: _reservePercent,
                          ),
                        );
                      },
                child: Text(text.financeSave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
