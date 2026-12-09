import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'l10n/app_localizations.dart';

class SetupPage extends StatefulWidget {
  const SetupPage({super.key, required this.client, required this.draft});

  final AuthClient client;
  final Map<String, dynamic> draft;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  late final Map<String, dynamic> _draft = Map.of(widget.draft);
  late int _step = _draft['step'] as int;
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  bool _failed = false;

  AppLocalizations get text => AppLocalizations.of(context)!;
  static final _currency = RegExp(r'^[A-Z]{3}$');
  static final _country = RegExp(r'^[A-Z]{2}$');
  static final _amount = RegExp(r'^[0-9]{1,14}(\.[0-9]{1,6})?$');

  Map<String, String> get _income => {
    'salary': text.setupSalary,
    'freelance': text.setupFreelance,
    'business': text.setupBusiness,
    'multiple': text.setupMultiple,
    'irregular': text.setupIrregular,
    'none': text.setupNoIncome,
  };

  Map<String, String> get _frequency => {
    'weekly': text.setupWeekly,
    'monthly': text.setupMonthly,
    'irregular': text.setupIrregular,
  };

  Map<String, String> get _interests => {
    'expenses': text.setupExpenses,
    'savings': text.setupSavings,
    'debts': text.setupDebts,
    'emergency': text.setupEmergency,
    'purchase': text.setupPurchase,
    'planning': text.setupPlanning,
  };

  Set<String> get _selected =>
      (_draft['interests'] as List? ?? []).cast<String>().toSet();

  Future<void> _save({
    required int step,
    bool close = false,
    bool complete = false,
  }) async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final result = await widget.client.saveSetup({
        ..._draft,
        'step': step,
        if (complete) 'completed': true,
      });
      if (!mounted) return;
      if (close || complete) {
        Navigator.of(context).pop(complete);
        return;
      }
      setState(() {
        _draft
          ..clear()
          ..addAll(result);
        _step = step;
      });
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    String key,
    String label, {
    RegExp? pattern,
    TextInputType? keyboard,
    int? length,
  }) {
    String normalize(String value) {
      final trimmed = value.trim();
      if (pattern == _currency || pattern == _country) {
        return trimmed.toUpperCase();
      }
      return pattern == _amount ? trimmed.replaceAll(',', '.') : trimmed;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey(key),
        initialValue: _draft[key]?.toString() ?? '',
        enabled: !_saving,
        maxLength: length,
        keyboardType: keyboard,
        decoration: InputDecoration(labelText: label),
        onChanged: (value) {
          final normalized = normalize(value);
          _draft[key] = normalized.isEmpty
              ? null
              : keyboard == TextInputType.number
              ? int.tryParse(normalized)
              : normalized;
        },
        validator: (value) {
          final normalized = normalize(value ?? '');
          if (normalized.isEmpty) return null;
          if (keyboard == TextInputType.number) {
            final day = int.tryParse(normalized);
            return day != null && day >= 1 && day <= 31
                ? null
                : text.authInvalid;
          }
          return pattern == null || pattern.hasMatch(normalized)
              ? null
              : text.authInvalid;
        },
      ),
    );
  }

  Widget _choice(String key, String label, Map<String, String> values) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _draft[key] as String?,
          decoration: InputDecoration(labelText: label),
          items: [
            DropdownMenuItem(value: '', child: Text(text.skip)),
            for (final entry in values.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _saving
              ? null
              : (value) => _draft[key] = value == '' ? null : value,
        ),
      );

  Widget _money(String key, String label) => _field(
    key,
    label,
    pattern: _amount,
    keyboard: const TextInputType.numberWithOptions(decimal: true),
  );

  Widget _currencyField(String key, String label) =>
      _field(key, label, pattern: _currency, length: 3);

  List<Widget> _content() => switch (_step) {
    1 => [
      _field('name', text.setupName, length: 100),
      _field('country', text.setupCountry, pattern: _country, length: 2),
    ],
    2 => [
      _currencyField('income_currency', text.setupIncomeCurrency),
      _currencyField('expense_currency', text.setupExpenseCurrency),
      _currencyField('reporting_currency', text.setupReportingCurrency),
      _currencyField('additional_currency', text.setupAdditionalCurrency),
    ],
    3 => [_choice('income_kind', text.setupIncome, _income)],
    4 => [
      _money('net_income', text.setupNetIncome),
      _choice('frequency', text.setupFrequency, _frequency),
      _field(
        'payday',
        text.setupPayday,
        keyboard: TextInputType.number,
        length: 2,
      ),
      _field(
        'advance_day',
        text.setupAdvanceDay,
        keyboard: TextInputType.number,
        length: 2,
      ),
      _money('advance_amount', text.setupAdvance),
      _field('additional_income', text.setupAdditionalIncome, length: 200),
    ],
    5 => [
      _money('cash_balance', text.setupCash),
      _money('card_balance', text.setupCard),
      _money('bank_balance', text.setupBank),
    ],
    6 => [
      for (final entry in _interests.entries)
        CheckboxListTile(
          title: Text(entry.value),
          value: _selected.contains(entry.key),
          onChanged: _saving
              ? null
              : (checked) {
                  final selected = _selected;
                  if (checked == true) {
                    selected.add(entry.key);
                  } else {
                    selected.remove(entry.key);
                  }
                  setState(() => _draft['interests'] = selected.toList());
                },
        ),
    ],
    _ => _review(),
  };

  List<Widget> _review() {
    final values = <String, Object?>{
      text.setupName: _draft['name'],
      text.setupCountry: _draft['country'],
      text.setupIncomeCurrency: _draft['income_currency'],
      text.setupExpenseCurrency: _draft['expense_currency'],
      text.setupReportingCurrency: _draft['reporting_currency'],
      text.setupAdditionalCurrency: _draft['additional_currency'],
      text.setupIncome: _income[_draft['income_kind']],
      text.setupNetIncome: _draft['net_income'],
      text.setupFrequency: _frequency[_draft['frequency']],
      text.setupPayday: _draft['payday'],
      text.setupAdvanceDay: _draft['advance_day'],
      text.setupAdvance: _draft['advance_amount'],
      text.setupAdditionalIncome: _draft['additional_income'],
      text.setupCash: _draft['cash_balance'],
      text.setupCard: _draft['card_balance'],
      text.setupBank: _draft['bank_balance'],
      if (_selected.isNotEmpty)
        text.setupInterests: _selected.map((key) => _interests[key]).join(', '),
    };
    return [
      for (final entry in values.entries)
        if (entry.value != null)
          ListTile(
            title: Text(entry.key),
            subtitle: Text(entry.value.toString()),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final headings = [
      text.setupPersonal,
      text.setupCurrencies,
      text.setupIncome,
      text.setupParameters,
      text.setupBalances,
      text.setupInterests,
      text.setupReview,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(text.setupTitle)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LinearProgressIndicator(value: _step / headings.length),
                    const SizedBox(height: 16),
                    Text(
                      headings[_step - 1],
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    Text(text.setupOptional),
                    const SizedBox(height: 16),
                    ..._content(),
                    if (_failed) Text(text.authUnavailable),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () => _save(
                              step: _step == 7 ? 7 : _step + 1,
                              complete: _step == 7,
                            ),
                      child: Text(_step == 7 ? text.setupFinish : text.next),
                    ),
                    if (_step > 1)
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => _save(step: _step - 1),
                        child: Text(text.setupBack),
                      ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => _save(step: _step, close: true),
                      child: Text(text.setupLater),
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
