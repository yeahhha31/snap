import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_activity.dart';
import 'auth_client.dart';
import 'business_account_picker.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';

typedef BusinessRequest = Future<Map<String, dynamic>> Function(
  String path, {
  String? method,
  Map<String, dynamic>? payload,
});

String businessDate(DateTime value) =>
    DateFormat('yyyy-MM-dd', 'en').format(value);

class SnapBusinessPayouts extends StatefulWidget {
  const SnapBusinessPayouts({
    super.key,
    required this.window,
    required this.request,
    required this.onBack,
    required this.onAccessExpired,
    this.onReminderDates,
  });

  final ActivityWindow window;
  final BusinessRequest request;
  final VoidCallback onBack;
  final VoidCallback onAccessExpired;
  final Future<void> Function(Object?)? onReminderDates;

  @override
  State<SnapBusinessPayouts> createState() => _SnapBusinessPayoutsState();
}

class _SnapBusinessPayoutsState extends State<SnapBusinessPayouts> {
  List<Map<String, dynamic>>? _items;
  bool _busy = false;
  bool _failed = false;
  bool _hasMore = false;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    _load(0);
  }

  Future<void> _perform(Future<void> Function() action) async {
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
        widget.onAccessExpired();
      } else {
        _failed = true;
      }
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read(int offset) async {
    final result = await widget.request(
      'business/payouts/list',
      payload: {
        'since': businessDate(widget.window.from),
        'through': businessDate(widget.window.through),
        'as_of': businessDate(DateTime.now()),
        'offset': offset,
      },
    );
    if (!mounted) return;
    await widget.onReminderDates?.call(result['business_reminders']);
    if (!mounted) return;
    _items = (result['items'] as List).cast<Map<String, dynamic>>();
    _offset = offset;
    _hasMore = result['has_more'] == true;
  }

  Future<void> _load(int offset) => _perform(() => _read(offset));

  Future<void> _openForm([Map<String, dynamic>? payout]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PayoutForm(
        window: widget.window,
        payout: payout,
        request: widget.request,
        onAccessExpired: widget.onAccessExpired,
      ),
    );
    if (saved == true && mounted) await _load(0);
  }

  Future<void> _changeState(Map<String, dynamic> payout, String state) async {
    if (state == 'cancelled') {
      final text = AppLocalizations.of(context)!;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(text.payoutCancel),
          content: Text(text.payoutCancelDetails),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(text.close),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(text.payoutCancel),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    await _perform(() async {
      await widget.request(
        'business/payouts/${payout['id']}/state',
        method: 'PUT',
        payload: {'state': state},
      );
      if (mounted) await _read(_offset);
    });
  }

  Widget _payoutCard(Map<String, dynamic> row, AppLocalizations text) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final currency = row['currency'] as String;
    String money(String field) =>
        formatMoney(row[field] as int, currency, locale);
    String date(String field) =>
        dates.format(DateTime.parse(row[field] as String));
    final status = row['status'] as String;
    final open = status != 'received' && status != 'cancelled';
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.payments_outlined),
        title: Text(row['source'] as String),
        subtitle: Text(
          '${text.payoutStatusLabel(status)} · ${money('expected_minor')}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          _line(
            text.businessPeriod,
            '${date('period_start')} – ${date('period_end')}',
          ),
          _line(text.payoutGross, money('gross_minor')),
          _line(text.payoutFee, money('fee_minor')),
          _line(text.payoutWithholding, money('withholding_minor')),
          _line(text.businessExpectedPayouts, money('expected_minor')),
          _line(text.payoutReceived, money('received_minor')),
          if (row['expected_on'] != null)
            _line(text.payoutDue, date('expected_on')),
          if (row['last_received_on'] != null)
            _line(text.payoutReceiptDate, date('last_received_on')),
          if (row['destination'] case final String label)
            _line(text.payoutDestination, label),
          if (row['overdue'] == true && status != 'delayed')
            _line(text.payoutStatusLabel('delayed'), date('expected_on')),
          if (open) ...[
            FilledButton(
              onPressed: _busy ? null : () => _openForm(row),
              child: Text(text.payoutRecordReceipt),
            ),
            Wrap(
              children: [
                if (row['state'] == 'pending')
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _changeState(row, 'processing'),
                    child: Text(text.payoutMarkProcessing),
                  ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _changeState(row, 'cancelled'),
                  child: Text(text.payoutCancel),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(String name, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(name)),
        const SizedBox(width: 8),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final local = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(text.payoutsTitle),
        leading: BackButton(onPressed: widget.onBack),
        actions: [
          IconButton(
            tooltip: text.financeRefresh,
            onPressed: _busy ? null : () => _load(0),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : () => _openForm(),
            icon: const Icon(Icons.add),
            label: Text(text.payoutAdd),
          ),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) Text(text.localLoadFailed),
          if (_items?.isEmpty == true) Text(text.payoutEmpty),
          for (final row in _items ?? const <Map<String, dynamic>>[])
            _payoutCard(row, text),
          if (_offset > 0 || _hasMore)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: local.previousPageTooltip,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _busy || _offset == 0
                      ? null
                      : () => _load(_offset - 50),
                ),
                IconButton(
                  tooltip: local.nextPageTooltip,
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _busy || !_hasMore
                      ? null
                      : () => _load(_offset + 50),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _PayoutForm extends StatefulWidget {
  const _PayoutForm({
    required this.window,
    required this.payout,
    required this.request,
    required this.onAccessExpired,
  });

  final ActivityWindow window;
  final Map<String, dynamic>? payout;
  final BusinessRequest request;
  final VoidCallback onAccessExpired;

  @override
  State<_PayoutForm> createState() => _PayoutFormState();
}

class _PayoutFormState extends State<_PayoutForm> {
  final _form = GlobalKey<FormState>();
  final _id = newLedgerId();
  final _source = TextEditingController();
  final _destination = TextEditingController();
  final _currency = TextEditingController(text: 'USD');
  final _amount = TextEditingController();
  final _fee = TextEditingController();
  final _withheld = TextEditingController();
  late DateTimeRange _period = DateTimeRange(
    start: widget.window.from,
    end: widget.window.through,
  );
  DateTime? _due;
  DateTime _received = DateTime.now();
  Map<String, dynamic>? _receiptAccount;
  bool _saving = false;
  bool _failed = false;

  bool get _isReceipt => widget.payout != null;
  String get _code =>
      (widget.payout?['currency'] as String?) ??
      _currency.text.trim().toUpperCase();

  int? _minor(TextEditingController field, {bool optional = false}) {
    if (optional && field.text.trim().isEmpty) return 0;
    return RegExp(r'^[A-Z]{3}$').hasMatch(_code)
        ? minorUnits(field.text, _code)
        : null;
  }

  @override
  void dispose() {
    for (final field in [
      _source,
      _destination,
      _currency,
      _amount,
      _fee,
      _withheld,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final prior = widget.payout;
    final amount = _minor(_amount)!;
    final payload = prior == null
        ? <String, dynamic>{
            'id': _id,
            'source': _source.text.trim(),
            'destination': _destination.text.trim().isEmpty
                ? null
                : _destination.text.trim(),
            'currency': _code,
            'gross_minor': amount,
            'fee_minor': _minor(_fee, optional: true),
            'withholding_minor': _minor(_withheld, optional: true),
            'period_start': businessDate(_period.start),
            'period_end': businessDate(_period.end),
            'expected_on': _due == null ? null : businessDate(_due!),
          }
        : <String, dynamic>{
            'id': _id,
            'amount_minor': amount,
            'received_on': businessDate(_received),
            if (_receiptAccount != null) 'account_id': _receiptAccount!['id'],
          };
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.request(
        prior == null
            ? 'business/payouts'
            : 'business/payouts/${prior['id']}/receipts',
        payload: payload,
      );
      if (mounted) Navigator.pop(context, true);
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context);
        widget.onAccessExpired();
      } else {
        _failed = true;
      }
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _selectReceiptAccount() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final result = await chooseBusinessAccount(
        context,
        widget.request,
        currency: _code,
      );
      if (mounted && result != null) {
        _receiptAccount = result.isEmpty ? null : result;
      }
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context);
        widget.onAccessExpired();
      } else {
        _failed = true;
      }
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final dates = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final now = DateTime.now();
    Widget moneyField(
      TextEditingController field,
      String label, {
      bool optional = false,
    }) => TextFormField(
      controller: field,
      enabled: !_saving,
      decoration: InputDecoration(labelText: label),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      validator: (_) {
        final amount = _minor(field, optional: optional);
        if (amount == null || amount < (optional ? 0 : 1)) {
          return text.authInvalid;
        }
        if (widget.payout case final payout? when field == _amount) {
          final remaining =
              (payout['expected_minor'] as int) -
              (payout['received_minor'] as int);
          if (amount > remaining) return text.authInvalid;
        }
        if (optional) {
          final gross = _minor(_amount);
          final fee = _minor(_fee, optional: true);
          final held = _minor(_withheld, optional: true);
          if (gross != null &&
              fee != null &&
              held != null &&
              fee + held >= gross) {
            return text.authInvalid;
          }
        }
        return null;
      },
    );
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(_isReceipt ? text.payoutRecordReceipt : text.payoutAdd),
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_isReceipt) ...[
                TextFormField(
                  controller: _source,
                  enabled: !_saving,
                  maxLength: 120,
                  decoration: InputDecoration(labelText: text.payoutSource),
                  validator: (_) =>
                      _source.text.trim().isEmpty ? text.authInvalid : null,
                ),
                TextFormField(
                  controller: _currency,
                  enabled: !_saving,
                  maxLength: 3,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(labelText: text.businessCurrency),
                  validator: (_) => RegExp(r'^[A-Z]{3}$').hasMatch(_code)
                      ? null
                      : text.authInvalid,
                ),
              ],
              if (_isReceipt)
                OutlinedButton.icon(
                  onPressed: _saving ? null : _selectReceiptAccount,
                  icon: const Icon(Icons.account_balance_outlined),
                  label: Text(
                    _receiptAccount?['name'] as String? ??
                        text.businessWithoutAccount,
                  ),
                ),
              moneyField(
                _amount,
                _isReceipt
                    ? '${text.financeAmount} · $_code'
                    : text.payoutGross,
              ),
              if (!_isReceipt) ...[
                moneyField(_fee, text.payoutFee, optional: true),
                moneyField(_withheld, text.payoutWithholding, optional: true),
                TextFormField(
                  controller: _destination,
                  enabled: !_saving,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: text.payoutDestination,
                  ),
                ),
                ListTile(
                  title: Text(text.businessPeriod),
                  subtitle: Text(
                    '${dates.format(_period.start)} – ${dates.format(_period.end)}',
                  ),
                  onTap: _saving
                      ? null
                      : () async {
                          final period = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2020),
                            lastDate: now,
                            initialDateRange: _period,
                          );
                          if (mounted && period != null) {
                            setState(() => _period = period);
                          }
                        },
                ),
              ],
              ListTile(
                title: Text(
                  _isReceipt ? text.payoutReceiptDate : text.payoutDue,
                ),
                subtitle: Text(
                  _isReceipt
                      ? dates.format(_received)
                      : _due == null
                      ? '—'
                      : dates.format(_due!),
                ),
                onTap: _saving
                    ? null
                    : () async {
                        final date = await showDatePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: _isReceipt ? now : DateTime(now.year + 10),
                          initialDate: _isReceipt ? _received : _due ?? now,
                        );
                        if (mounted && date != null) {
                          setState(() {
                            if (_isReceipt) {
                              _received = date;
                            } else {
                              _due = date;
                            }
                          });
                        }
                      },
              ),
              if (_failed) Text(text.financeSaveFailed),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(text.close),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(text.financeSave),
          ),
        ],
      ),
    );
  }
}
