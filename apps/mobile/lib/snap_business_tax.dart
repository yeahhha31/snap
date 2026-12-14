import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'business_account_picker.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_payouts.dart';

class SnapBusinessTax extends StatefulWidget {
  const SnapBusinessTax({
    super.key,
    required this.request,
    required this.onAccessExpired,
  });

  final BusinessRequest request;
  final VoidCallback onAccessExpired;

  @override
  State<SnapBusinessTax> createState() => _SnapBusinessTaxState();
}

class _SnapBusinessTaxState extends State<SnapBusinessTax> {
  final _items = <Map<String, dynamic>>[];
  bool _busy = false;
  bool _failed = false;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await widget.request(
        'business/tax?offset=${append ? _items.length : 0}',
      );
      if (!mounted) return;
      if (!append) _items.clear();
      _items.addAll((result['items'] as List).cast<Map<String, dynamic>>());
      _more = result['has_more'] == true;
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        _expire();
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _expire() {
    Navigator.pop(context);
    widget.onAccessExpired();
  }

  Future<void> _open(Widget dialog) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => dialog,
    );
    if (!mounted) return;
    if (result == true) {
      await _load();
    } else if (result == false) {
      _expire();
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Snap Tax'),
        actions: [
          IconButton(
            tooltip: text.financeRefresh,
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_failed) Text(text.localLoadFailed),
          Text(text.businessTaxPlanning),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () => _open(_TaxPlanForm(request: widget.request)),
            icon: const Icon(Icons.add),
            label: Text(text.businessTaxAdd),
          ),
          for (final item in _items) _taxCard(item, text, locale),
          if (_more)
            TextButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: Text(MaterialLocalizations.of(context).nextPageTooltip),
            ),
        ],
      ),
    );
  }

  Widget _taxCard(
    Map<String, dynamic> item,
    AppLocalizations text,
    String locale,
  ) {
    final due = DateTime.parse(item['due_on'] as String);
    final daysLeft = DateTime.utc(due.year, due.month, due.day)
        .difference(DateTime.parse('${businessDate(DateTime.now())}T00:00:00Z'))
        .inDays;
    final paid = BigInt.parse(item['paid_minor'] as String);
    final estimated = BigInt.from(item['estimated_minor'] as int);
    final currency = item['currency'] as String;
    final cadence = item['cadence'] as String;
    final reminder = item['reminder_days'] as int?;
    String money(BigInt amount) => formatExactMoney(amount, currency, locale);
    return Card(
      child: ExpansionTile(
        title: Text(item['name'] as String),
        subtitle: Text(
          [
            '${text.businessTaxDue} · ${DateFormat.yMMMd(locale).format(due)}',
            if (paid < estimated && reminder != null && daysLeft <= reminder)
              daysLeft < 0 ? text.businessTaxOverdue : text.businessTaxDueSoon,
          ].join('\n'),
        ),
        children: [
          ListTile(
            title: Text('${text.businessTaxEstimated} · ${money(estimated)}'),
            subtitle: Text(
              [
                '${text.businessReserved} · ${money(BigInt.from(item['reserved_minor'] as int))}',
                '${text.businessTaxPaid} · ${money(paid)}',
                cadence == 'once'
                    ? text.businessTaxOnce
                    : text.businessCadenceLabel(cadence),
              ].join('\n'),
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _open(
                        _TaxAmountForm(item: item, request: widget.request),
                      ),
                child: Text(text.businessTaxSetReserve),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _open(
                        _TaxAmountForm(
                          item: item,
                          request: widget.request,
                          payment: true,
                        ),
                      ),
                child: Text(text.businessTaxRecordPayment),
              ),
              if (cadence != 'once')
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _open(
                          _TaxPlanForm(request: widget.request, prior: item),
                        ),
                  child: Text(text.businessTaxNext),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TaxPlanForm extends StatefulWidget {
  const _TaxPlanForm({required this.request, this.prior});

  final BusinessRequest request;
  final Map<String, dynamic>? prior;

  @override
  State<_TaxPlanForm> createState() => _TaxPlanFormState();
}

class _TaxPlanFormState extends State<_TaxPlanForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.prior?['name'] as String?,
  );
  late final _base = TextEditingController(
    text: widget.prior == null
        ? null
        : moneyInput(widget.prior!['base_minor'] as int, _currency),
  );
  late final _rate = TextEditingController(
    text: widget.prior == null
        ? null
        : moneyInput(widget.prior!['rate_bp'] as int, 'USD'),
  );
  late final _reminder = TextEditingController(
    text: widget.prior?['reminder_days']?.toString(),
  );
  late String? _accountId = widget.prior?['account_id'] as String?;
  String? _accountName;
  late String _currency = widget.prior?['currency'] as String? ?? 'USD';
  late String _cadence = widget.prior?['cadence'] as String? ?? 'once';
  late DateTime _due = _nextDue();
  Map<String, Object?>? _sent;
  String _id = newLedgerId();
  bool _busy = false;
  bool _failed = false;

  DateTime _nextDue() {
    final date = widget.prior?['due_on'] as String?;
    if (date == null) return DateTime.now();
    final previous = DateTime.parse(date);
    final months = switch (_cadence) {
      'monthly' => 1,
      'quarterly' => 3,
      'yearly' => 12,
      _ => 0,
    };
    final lastDay = DateTime(previous.year, previous.month + months + 1, 0).day;
    return DateTime(
      previous.year,
      previous.month + months,
      previous.day.clamp(1, lastDay),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _base.dispose();
    _rate.dispose();
    _reminder.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, false);
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _account() => _run(() async {
    final selected = await chooseBusinessAccount(context, widget.request);
    if (!mounted || selected == null) return;
    if (selected['currency'] case final String currency) {
      if (currency != _currency) _base.clear();
      _currency = currency;
    }
    _accountId = selected['id'] as String?;
    _accountName = selected['name'] as String?;
  });

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final data = <String, Object?>{
      'account_id': _accountId,
      'name': _name.text.trim(),
      'currency': _currency,
      'base_minor': minorUnits(_base.text, _currency),
      'rate_bp': minorUnits(_rate.text, 'USD'),
      'cadence': _cadence,
      'due_on': businessDate(_due),
      'reminder_days': int.tryParse(_reminder.text.trim()),
    };
    if (_sent case final previous?) {
      if (data.entries.any((item) => item.value != previous[item.key])) {
        _id = newLedgerId();
      }
    }
    _sent = data;
    await _run(() async {
      await widget.request('business/tax', payload: {'id': _id, ...data});
      if (mounted) Navigator.pop(context, true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return AlertDialog(
      scrollable: true,
      title: Text(text.businessTaxAdd),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                enabled: !_busy,
                maxLength: 80,
                decoration: InputDecoration(labelText: text.businessTaxName),
                validator: (value) =>
                    value!.trim().isEmpty ? text.authInvalid : null,
              ),
              FormField<String>(
                validator: (_) => _accountId == null ? text.authInvalid : null,
                builder: (state) => Column(
                  children: [
                    OutlinedButton(
                      onPressed: _busy ? null : _account,
                      child: Text(
                        _accountName ??
                            (_accountId == null
                                ? text.businessTaxChooseAccount
                                : '${text.authAccount} · $_currency'),
                      ),
                    ),
                    if (state.errorText case final error?) Text(error),
                  ],
                ),
              ),
              TextFormField(
                controller: _base,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '${text.businessTaxBase} · $_currency',
                ),
                validator: (value) =>
                    (minorUnits(value ?? '', _currency) ?? -1) < 0
                    ? text.authInvalid
                    : null,
              ),
              TextFormField(
                controller: _rate,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: text.businessTaxRate),
                validator: (value) {
                  final basis = minorUnits(value ?? '', 'USD');
                  return basis == null || basis < 0 || basis > 10000
                      ? text.authInvalid
                      : null;
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: _cadence,
                isExpanded: true,
                items: [
                  for (final cadence in [
                    'once',
                    'monthly',
                    'quarterly',
                    'yearly',
                  ])
                    DropdownMenuItem(
                      value: cadence,
                      child: Text(
                        cadence == 'once'
                            ? text.businessTaxOnce
                            : text.businessCadenceLabel(cadence),
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _cadence = value!),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final date = await showDatePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2100),
                          initialDate: _due,
                        );
                        if (mounted && date != null) {
                          setState(() => _due = date);
                        }
                      },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                  '${text.businessTaxDue} · ${DateFormat.yMMMd(locale).format(_due)}',
                ),
              ),
              TextFormField(
                controller: _reminder,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: text.businessTaxReminder,
                ),
                validator: (value) {
                  if (value!.trim().isEmpty) return null;
                  final days = int.tryParse(value);
                  return days == null || days < 0 || days > 90
                      ? text.authInvalid
                      : null;
                },
              ),
              if (_failed) Text(text.financeSaveFailed),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(text.close),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(text.financeSave),
        ),
      ],
    );
  }
}

class _TaxAmountForm extends StatefulWidget {
  const _TaxAmountForm({
    required this.item,
    required this.request,
    this.payment = false,
  });

  final Map<String, dynamic> item;
  final BusinessRequest request;
  final bool payment;

  @override
  State<_TaxAmountForm> createState() => _TaxAmountFormState();
}

class _TaxAmountFormState extends State<_TaxAmountForm> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.payment
        ? null
        : moneyInput(widget.item['reserved_minor'] as int, _currency),
  );
  String get _currency => widget.item['currency'] as String;
  DateTime _date = DateTime.now();
  ({int amount, String date, String id})? _sent;
  bool _busy = false;
  bool _failed = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final amount = minorUnits(_amount.text, _currency)!;
    final date = businessDate(_date);
    final prior = _sent;
    final id = prior != null && prior.amount == amount && prior.date == date
        ? prior.id
        : newLedgerId();
    _sent = (amount: amount, date: date, id: id);
    setState(() {
      _busy = true;
      _failed = false;
    });
    final tax = "business/tax/${widget.item['id']}";
    try {
      await widget.request(
        widget.payment ? '$tax/payments' : '$tax/reserve',
        method: widget.payment ? 'POST' : 'PUT',
        payload: {
          'amount_minor': amount,
          if (widget.payment) ...{'id': id, 'paid_on': date},
        },
      );
      if (mounted) Navigator.pop(context, true);
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, false);
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.payment
            ? text.businessTaxRecordPayment
            : text.businessTaxSetReserve,
      ),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _amount,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: '${text.financeAmount} · $_currency',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (value) {
                final amount = minorUnits(value ?? '', _currency);
                return amount == null || amount < (widget.payment ? 1 : 0)
                    ? text.authInvalid
                    : null;
              },
            ),
            if (widget.payment)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final date = await showDatePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now(),
                          initialDate: _date,
                        );
                        if (mounted && date != null) {
                          setState(() => _date = date);
                        }
                      },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(DateFormat.yMMMd(locale).format(_date)),
              ),
            if (_failed) Text(text.financeSaveFailed),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(text.close),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(text.financeSave),
        ),
      ],
    );
  }
}
