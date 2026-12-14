import 'package:material_ui/material_ui.dart';

import 'finance_page.dart';
import 'money.dart';
import 'goal_automation.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';

class GoalAutomationPage extends StatefulWidget {
  const GoalAutomationPage({
    super.key,
    required this.ledger,
    required this.goal,
    required this.accounts,
  });

  final LocalLedger ledger;
  final JournalEntry goal;
  final List<JournalEntry> accounts;

  @override
  State<GoalAutomationPage> createState() => _GoalAutomationPageState();
}

class _GoalAutomationPageState extends State<GoalAutomationPage> {
  final _form = GlobalKey<FormState>();
  late final _saved = GoalAutomation.fromAccount(widget.goal);
  late final _currency = widget.goal['currency'] as String;
  late final _sources = widget.accounts
      .where(
        (account) =>
            account['archived'] != true &&
            account['goal_target_minor'] == null &&
            account['currency'] == _currency,
      )
      .toList();
  late String? _source = _sources.any((row) => row['id'] == _saved?.sourceId)
      ? _saved?.sourceId
      : _sources.firstOrNull?['id'] as String?;
  late bool _enabled = _saved?.enabled ?? false;
  late bool _daily = _saved?.dailyLeftover ?? false;
  late bool _beforeSalary = _saved?.beforeSalary ?? false;
  final _amounts = <String, int>{};
  bool _saving = false;

  Widget _amount(
    String key,
    String label,
    int saved,
    String currency, {
    int? maximum,
  }) {
    final text = AppLocalizations.of(context)!;
    return TextFormField(
      initialValue: saved == 0 ? '' : moneyInput(saved, currency),
      decoration: InputDecoration(
        labelText: label,
        suffixText: key == 'percentage' ? '%' : currency,
      ),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      validator: (value) {
        final amount = minorUnits(
          value?.trim().isNotEmpty == true ? value! : '0',
          currency,
        );
        return amount == null ||
                amount < 0 ||
                (maximum != null && amount > maximum)
            ? text.authInvalid
            : null;
      },
      onSaved: (value) =>
          _amounts[key] = minorUnits(value ?? '', currency) ?? 0,
    );
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    _form.currentState!.save();
    final source = _source;
    setState(() => _saving = true);
    try {
      final GoalAutomation? rule = source == null || !_enabled
          ? null
          : GoalAutomation(
              sourceId: source,
              enabled: true,
              incomeBasisPoints: _amounts['percentage'] ?? 0,
              salaryMinor: _amounts['salary'] ?? 0,
              roundUpMinor: _amounts['round'] ?? 0,
              protectedMinor: _amounts['protected'] ?? 0,
              dailyLeftover: _daily,
              beforeSalary: _beforeSalary,
            );
      await widget.ledger.saveGoalAutomation(widget.goal['id'] as String, rule);
      if (mounted) Navigator.pop(context);
    } on Exception {
      if (!mounted) return;
      final text = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final allowed = widget.ledger.canUsePlus;
    return Scaffold(
      appBar: AppBar(title: Text(text.goalAutoTitle)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              DropdownButtonFormField<String>(
                initialValue: _source,
                decoration: InputDecoration(labelText: text.authAccount),
                items: [
                  for (final account in _sources)
                    DropdownMenuItem(
                      value: account['id'] as String,
                      child: Text(account['name'] as String),
                    ),
                ],
                onChanged: allowed && _sources.isNotEmpty
                    ? (value) => setState(() => _source = value)
                    : null,
              ),
              if (allowed && _source != null) ...[
                _amount(
                  'percentage',
                  text.goalAutoIncome,
                  _saved?.incomeBasisPoints ?? 0,
                  'USD',
                  maximum: 10000,
                ),
                _amount(
                  'salary',
                  text.goalAutoSalary,
                  _saved?.salaryMinor ?? 0,
                  _currency,
                ),
                _amount(
                  'round',
                  text.goalAutoRound,
                  _saved?.roundUpMinor ?? 0,
                  _currency,
                ),
                _amount(
                  'protected',
                  text.goalAutoProtected,
                  _saved?.protectedMinor ?? 0,
                  _currency,
                ),
                CheckboxListTile(
                  title: Text(text.goalAutoDaily),
                  value: _daily,
                  onChanged: (value) => setState(() => _daily = value ?? false),
                ),
                CheckboxListTile(
                  title: Text(text.goalAutoBeforeSalary),
                  value: _beforeSalary,
                  onChanged: (value) =>
                      setState(() => _beforeSalary = value ?? false),
                ),
              ],
              Card(
                child: CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(text.goalAutoTitle),
                  subtitle: !allowed ? const Text('Snap Plus') : null,
                  value: allowed && _enabled,
                  onChanged: !allowed || _source == null
                      ? null
                      : (value) => setState(() => _enabled = value ?? false),
                ),
              ),
              FilledButton(
                onPressed: _saving || !allowed ? null : _save,
                child: Text(text.financeSave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
