import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'business_account_picker.dart';
import 'business_expense_category.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';

import 'snap_business_payouts.dart' show BusinessRequest, businessDate;
import 'theme.dart';

const _cadences = ['weekly', 'monthly', 'quarterly', 'yearly'];

class SnapBusinessSchedule extends StatefulWidget {
  const SnapBusinessSchedule({
    super.key,
    required this.request,
    required this.onBack,
    required this.onAccessExpired,
    this.onReminderDates,
  });

  final BusinessRequest request;
  final VoidCallback onBack;
  final VoidCallback onAccessExpired;
  final Future<void> Function(Object?)? onReminderDates;

  @override
  State<SnapBusinessSchedule> createState() => _SnapBusinessScheduleState();
}

class _SnapBusinessScheduleState extends State<SnapBusinessSchedule> {
  List<Map<String, dynamic>>? _items;
  bool _busy = false;
  bool _failed = false;
  bool _hasMore = false;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    _perform(() => _read(0));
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
    final today = businessDate(DateTime.now());
    final result = await widget.request(
      'business/scheduled?offset=$offset&reminders_on=$today',
    );
    if (!mounted) return;
    await widget.onReminderDates?.call(result['business_reminders']);
    if (!mounted) return;
    _items = (result['items'] as List).cast<Map<String, dynamic>>();
    _hasMore = result['has_more'] == true;
    _offset = offset;
  }

  Future<void> _sync(int offset) => _perform(() async {
    await widget.request(
      'business/scheduled/run',
      payload: {'today': businessDate(DateTime.now())},
    );
    if (mounted) await _read(offset);
  });

  Future<void> _edit([Map<String, dynamic>? row]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _ScheduleForm(
        row: row,
        request: widget.request,
        onAccessExpired: widget.onAccessExpired,
      ),
    );
    if (saved == true && mounted) await _sync(0);
  }

  Future<void> _state(Map<String, dynamic> row, String action) async {
    final archived = row['archived'] == true;
    final paused = row['paused'] == true;
    await _perform(() async {
      await widget.request(
        'business/scheduled/${row['id']}/state',
        method: 'PUT',
        payload: {
          'archived': action == 'archive' ? !archived : archived,
          'paused': action == 'pause' ? !paused : paused,
        },
      );
      if (mounted) await _read(0);
    });
  }

  Future<void> _resolve(Map<String, dynamic> row, String action) async {
    await _perform(() async {
      await widget.request(
        'business/scheduled/${row['id']}/occurrence',
        payload: {
          'today': businessDate(DateTime.now()),
          'due_on': row['next_on'],
          'action': action,
        },
      );
      if (mounted) await _read(_offset);
    });
  }

  Widget _item(Map<String, dynamic> row, AppLocalizations text) {
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final due = DateTime.parse(row['next_on'] as String);
    final archived = row['archived'] == true;
    final paused = row['paused'] == true;
    final today = businessDate(DateTime.now());
    final open =
        !archived &&
        !paused &&
        (row['next_on'] as String).compareTo(today) <= 0;
    return Card(
      child: ExpansionTile(
        leading: Icon(
          open ? Icons.event_busy_outlined : Icons.event_repeat_outlined,
          color: open ? theme.colorScheme.error : null,
        ),
        title: Text(row['description'] as String),
        subtitle: Text(
          [
            formatMoney(
              row['amount_minor'] as int,
              row['currency'] as String,
              locale,
            ),
            if (row['account_name'] case final String accountName) accountName,
            dates.format(due),
            if (archived) text.financeArchived,
            if (paused && !archived) text.businessSchedulePaused,
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(text.businessCadenceLabel(row['cadence'] as String)),
            subtitle: Text(
              businessCategoryLabel(
                text,
                row['expense_category'] as String?,
                row['custom_category'] as String?,
              ),
            ),
            trailing: open ? Text(text.businessScheduleDue) : null,
          ),
          if (row['automatic'] == true)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(text.businessScheduleAuto),
            ),
          if (open) ...[
            FilledButton(
              onPressed: _busy ? null : () => _resolve(row, 'record'),
              child: Text(text.businessScheduleRecord),
            ),
            TextButton(
              onPressed: _busy ? null : () => _resolve(row, 'skip'),
              child: Text(text.businessScheduleSkip),
            ),
          ],
          Wrap(
            children: [
              if (!archived) ...[
                TextButton(
                  onPressed: _busy ? null : () => _edit(row),
                  child: Text(text.businessScheduleEdit),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _state(row, 'pause'),
                  child: Text(
                    paused
                        ? text.businessScheduleResume
                        : text.businessSchedulePause,
                  ),
                ),
              ],
              TextButton(
                onPressed: _busy ? null : () => _state(row, 'archive'),
                child: Text(
                  archived
                      ? text.businessScheduleRestore
                      : text.businessScheduleArchive,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final labels = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(text.businessSchedules),
        leading: BackButton(onPressed: widget.onBack),
        actions: [
          IconButton(
            tooltip: text.financeRefresh,
            onPressed: _busy ? null : () => _sync(0),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : () => _edit(),
            icon: const Icon(Icons.add),
            label: Text(text.businessScheduleAdd),
          ),
          const SizedBox(height: snapCardGap),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) Text(text.localLoadFailed),
          if (_items?.isEmpty == true) Text(text.businessScheduleEmpty),
          for (final item in _items ?? const <Map<String, dynamic>>[])
            KeyedSubtree(key: ValueKey(item['id']), child: _item(item, text)),
          if (_offset > 0 || _hasMore)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: labels.previousPageTooltip,
                  onPressed: _busy || _offset == 0
                      ? null
                      : () => _perform(() => _read(_offset - 50)),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: labels.nextPageTooltip,
                  onPressed: _busy || !_hasMore
                      ? null
                      : () => _perform(() => _read(_offset + 50)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ScheduleForm extends StatefulWidget {
  const _ScheduleForm({
    required this.row,
    required this.request,
    required this.onAccessExpired,
  });

  final Map<String, dynamic>? row;
  final BusinessRequest request;
  final VoidCallback onAccessExpired;

  @override
  State<_ScheduleForm> createState() => _ScheduleFormState();
}

class _ScheduleFormState extends State<_ScheduleForm> {
  final _form = GlobalKey<FormState>();
  final _id = newLedgerId();
  late final _description = TextEditingController(
    text: widget.row?['description'] as String?,
  );
  late final _currency = TextEditingController(
    text: widget.row?['currency'] as String? ?? 'USD',
  );
  late final _amount = TextEditingController(
    text: widget.row == null
        ? null
        : moneyInput(widget.row!['amount_minor'] as int, _currency.text),
  );
  late final _custom = TextEditingController(
    text: widget.row?['custom_category'] as String?,
  );
  late String? _category = widget.row?['expense_category'] as String?;
  late String? _accountId = widget.row?['account_id'] as String?;
  late String? _accountName = widget.row?['account_name'] as String?;
  late bool _automatic = widget.row?['automatic'] == true;
  String _cadence = 'monthly';
  DateTime _first = DateTime.now();
  bool _saving = false;
  bool _failed = false;

  String get _code => _currency.text.trim().toUpperCase();

  @override
  void dispose() {
    for (final controller in [_description, _currency, _amount, _custom]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final previous = widget.row;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.request(
        previous == null
            ? 'business/scheduled'
            : 'business/scheduled/${previous['id']}',
        method: previous == null ? null : 'PUT',
        payload: {
          'description': _description.text.trim(),
          'currency': _code,
          'amount_minor': minorUnits(_amount.text, _code),
          'automatic': _automatic,
          'account_id': _accountId,
          ...expenseCategoryPayload((code: _category, custom: _custom.text)),
          if (previous == null) ...{
            'id': _id,
            'cadence': _cadence,
            'first_on': businessDate(_first),
          },
        },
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

  Future<void> _selectAccount() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final selected = await chooseBusinessAccount(context, widget.request);
      if (!mounted || selected == null) return;
      _accountId = selected['id'] as String?;
      _accountName = selected['name'] as String?;
      if (selected['currency'] case final String currency) {
        if (_code != currency) _amount.clear();
        _currency.text = currency;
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
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.row == null
              ? text.businessScheduleAdd
              : text.businessScheduleEdit,
        ),
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _description,
                maxLength: 160,
                enabled: !_saving,
                decoration: InputDecoration(labelText: text.operationNote),
                validator: (_) =>
                    _description.text.trim().isEmpty ? text.authInvalid : null,
              ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _selectAccount,
                icon: const Icon(Icons.account_balance_outlined),
                label: Text(_accountName ?? text.businessWithoutAccount),
              ),
              TextFormField(
                controller: _currency,
                readOnly: _accountId != null,
                maxLength: 3,
                enabled: !_saving,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: text.businessCurrency),
                validator: (_) => RegExp(r'^[A-Z]{3}$').hasMatch(_code)
                    ? null
                    : text.authInvalid,
              ),
              TextFormField(
                controller: _amount,
                enabled: !_saving,
                decoration: InputDecoration(labelText: text.financeAmount),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (_) => (minorUnits(_amount.text, _code) ?? 0) > 0
                    ? null
                    : text.authInvalid,
              ),
              BusinessCategoryField(
                code: _category,
                custom: _custom,
                enabled: !_saving,
                onChanged: (value) => setState(() => _category = value),
              ),
              if (widget.row == null) ...[
                DropdownButtonFormField<String>(
                  initialValue: _cadence,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: text.businessScheduleCadence,
                  ),
                  items: [
                    for (final cadence in _cadences)
                      DropdownMenuItem(
                        value: cadence,
                        child: Text(text.businessCadenceLabel(cadence)),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _cadence = value!),
                ),
                ListTile(
                  title: Text(text.businessScheduleFirst),
                  subtitle: Text(dates.format(_first)),
                  onTap: _saving
                      ? null
                      : () async {
                          final date = await showDatePicker(
                            context: context,
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2090, 12, 31),
                            initialDate: _first,
                          );
                          if (mounted && date != null) {
                            setState(() => _first = date);
                          }
                        },
                ),
              ],
              SwitchListTile(
                value: _automatic,
                title: Text(text.businessScheduleAuto),
                subtitle: Text(text.businessScheduleAutoDetails),
                contentPadding: EdgeInsets.zero,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _automatic = value),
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
