import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_activity.dart';
import 'auth_client.dart';
import 'business_account_picker.dart';
import 'business_expense_category.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_accounts.dart';
import 'snap_business_attachments.dart';
import 'snap_business_payouts.dart';
import 'snap_business_schedule.dart';
import 'snap_business_tax.dart';
import 'theme.dart';

enum _BusinessKind {
  revenue,
  expense,
  tax;

  String label(AppLocalizations text) => switch (this) {
    revenue => text.businessRevenue,
    expense => text.financeExpense,
    tax => text.businessTax,
  };
}

class SnapBusinessPage extends StatefulWidget {
  const SnapBusinessPage({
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
  State<SnapBusinessPage> createState() => _SnapBusinessPageState();
}

class _SnapBusinessPageState extends State<SnapBusinessPage> {
  final _expenseReportController = ExpansibleController();
  ActivityPeriod _period = ActivityPeriod.month;
  DateTimeRange? _custom;
  Map<String, dynamic>? _overview;
  bool _busy = false;
  bool _failed = false;
  int _offset = 0;
  bool _showPayouts = false;
  bool _showSchedule = false;
  ({String code, String? custom, String currency})? _expenseFilter;

  ActivityWindow get _window {
    final range = _custom;
    if (_period == ActivityPeriod.custom && range != null) {
      return (from: range.start, through: range.end);
    }
    return activityWindow(_period, DateTime.now());
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _expenseReportController.dispose();
    super.dispose();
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
    final window = _window;
    final filter = _expenseFilter;
    final result = await widget.request(
      'business/overview',
      payload: {
        'since': businessDate(window.from),
        'through': businessDate(window.through),
        'offset': offset,
        'run_schedule_on': businessDate(DateTime.now()),
        if (filter != null) ...{
          'expense_category': filter.code,
          'expense_currency': filter.currency,
          if (filter.custom != null) 'custom_category': filter.custom,
        },
      },
    );
    if (!mounted) return;
    await widget.onReminderDates?.call(result['business_reminders']);
    if (!mounted) return;
    _overview = result;
    _offset = offset;
  }

  Future<void> _load([int offset = 0]) => _perform(() => _read(offset));

  Future<void> _choosePeriod(ActivityPeriod? period) async {
    if (period == null || _busy) return;
    if (period == ActivityPeriod.custom) {
      final range = await showDateRangePicker(
        context: context,
        initialDateRange: _custom,
        firstDate: DateTime(2020),
        lastDate: DateTime.now(),
      );
      if (!mounted || range == null) return;
      _custom = range;
    }
    _period = period;
    _overview = null;
    await _load();
  }

  Future<void> _record() async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _BusinessEntryDialog(
        date: _window.through,
        request: widget.request,
        onAccessExpired: widget.onAccessExpired,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _editCategory(Map<String, dynamic> row) async {
    final category = await chooseBusinessCategory(context, (
      code: row['expense_category'] as String?,
      custom: row['custom_category'] as String?,
    ));
    if (category == null || !mounted) return;
    await _perform(() async {
      await widget.request(
        'business/entries/${row['id']}/category',
        method: 'PUT',
        payload: expenseCategoryPayload(category),
      );
      if (mounted) await _read(0);
    });
  }

  Future<void> _showAttachments(Map<String, dynamic> row) async {
    final expired = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => BusinessAttachmentsDialog(
        entryId: row['id'] as String,
        request: widget.request,
      ),
    );
    if (mounted && expired == true) widget.onAccessExpired();
  }

  Future<void> _void(Map<String, dynamic> row, AppLocalizations text) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.businessVoid),
        content: Text(text.businessVoidDetails),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.businessVoid),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _perform(() async {
      await widget.request('business/entries/${row['id']}', method: 'DELETE');
      if (mounted) await _read(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showSchedule) {
      void closeSchedule() {
        setState(() => _showSchedule = false);
        _load();
      }

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closeSchedule();
        },
        child: SnapBusinessSchedule(
          request: widget.request,
          onBack: closeSchedule,
          onAccessExpired: widget.onAccessExpired,
          onReminderDates: widget.onReminderDates,
        ),
      );
    }
    if (_showPayouts) {
      void closePayouts() {
        setState(() => _showPayouts = false);
        _load();
      }

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closePayouts();
        },
        child: SnapBusinessPayouts(
          window: _window,
          request: widget.request,
          onBack: closePayouts,
          onAccessExpired: widget.onAccessExpired,
          onReminderDates: widget.onReminderDates,
        ),
      );
    }
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final totals = (_overview?['totals'] as List?)
        ?.cast<Map<String, dynamic>>();
    final rows =
        (_overview?['items'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Snap Business'),
        leading: BackButton(onPressed: widget.onBack),
        actions: [
          IconButton(
            tooltip: 'Snap Tax',
            icon: const Icon(Icons.calculate_outlined),
            onPressed: _busy
                ? null
                : () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => SnapBusinessTax(
                          request: widget.request,
                          onAccessExpired: widget.onAccessExpired,
                        ),
                      ),
                    );
                    if (mounted) await _load();
                  },
          ),
          IconButton(
            tooltip: text.businessAccounts,
            icon: const Icon(Icons.account_balance_outlined),
            onPressed: _busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => SnapBusinessAccounts(
                        request: widget.request,
                        onAccessExpired: widget.onAccessExpired,
                      ),
                    ),
                  ),
          ),
          IconButton(
            tooltip: text.financeRefresh,
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          InputDecorator(
            decoration: InputDecoration(labelText: text.businessPeriod),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<ActivityPeriod>(
                value: _period,
                isExpanded: true,
                items: [
                  for (final period in [
                    ActivityPeriod.week,
                    ActivityPeriod.month,
                    ActivityPeriod.quarter,
                    ActivityPeriod.year,
                    ActivityPeriod.custom,
                  ])
                    DropdownMenuItem(
                      value: period,
                      child: Text(text.analyticsPeriodLabel(period.name)),
                    ),
                ],
                onChanged: _busy ? null : _choosePeriod,
              ),
            ),
          ),
          const SizedBox(height: snapCardGap),
          if (_custom case final range? when _period == ActivityPeriod.custom)
            Text('${dates.format(range.start)} – ${dates.format(range.end)}'),
          if (_busy) const LinearProgressIndicator(),
          if (_failed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(text.localLoadFailed),
              ),
            ),
          if (totals != null && totals.isEmpty)
            Card(child: ListTile(title: Text(text.businessEmpty))),
          if (totals != null)
            for (final total in totals) _summary(total, text, locale),
          _payoutSummary(text, locale),
          if ((_overview?['fx_differences'] as List?)?.isNotEmpty == true)
            _fxSummary(text, locale),
          _expenseReport(text, locale),
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_repeat_outlined),
              title: Text(text.businessSchedules),
              subtitle: switch (_overview?['scheduled_due']) {
                final int count when count > 0 => Text(
                  text.businessScheduleAttention(count),
                ),
                _ => null,
              },
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy ? null : () => setState(() => _showSchedule = true),
            ),
          ),
          const SizedBox(height: snapCardGap),
          FilledButton.icon(
            onPressed: _busy ? null : _record,
            icon: const Icon(Icons.add),
            label: Text(text.businessAdd),
          ),
          if (_expenseFilter case final filter?) ...[
            const SizedBox(height: snapCardGap),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: InputChip(
                label: Text(
                  '${businessCategoryLabel(text, filter.code, filter.custom)} · ${filter.currency}',
                ),
                onDeleted: _busy
                    ? null
                    : () {
                        _expenseFilter = null;
                        _load();
                      },
              ),
            ),
            if (!_busy && rows.isEmpty) Text(text.businessEmpty),
          ],
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(text.businessEntries, style: theme.textTheme.titleLarge),
            for (final row in rows)
              Card(
                child: ListTile(
                  title: Text(
                    row['transfer_fee_id'] != null
                        ? businessCategoryLabel(text, 'bank_fees', null)
                        : row['description'] as String,
                  ),
                  subtitle: Text(
                    [
                      _BusinessKind.values
                          .byName(row['kind'] as String)
                          .label(text),
                      if (row['kind'] == 'expense')
                        businessCategoryLabel(
                          text,
                          row['expense_category'] as String?,
                          row['custom_category'] as String?,
                        ),
                      if (row['account_name'] case final String accountName)
                        accountName,
                      dates.format(DateTime.parse(row['booked_on'] as String)),
                      formatMoney(
                        row['amount_minor'] as int,
                        row['currency'] as String,
                        locale,
                      ),
                    ].join(' · '),
                  ),
                  trailing: row['kind'] == 'expense'
                      ? PopupMenuButton<String>(
                          enabled: !_busy,
                          onSelected: (action) {
                            if (action == 'category') {
                              _editCategory(row);
                            } else if (action == 'attachments') {
                              _showAttachments(row);
                            } else {
                              _void(row, text);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'category',
                              child: Text(text.businessCategoryEdit),
                            ),
                            PopupMenuItem(
                              value: 'attachments',
                              child: Text(text.businessAttachments),
                            ),
                            PopupMenuItem(
                              value: 'void',
                              child: Text(text.businessVoid),
                            ),
                          ],
                        )
                      : IconButton(
                          tooltip: text.businessVoid,
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: _busy ? null : () => _void(row, text),
                        ),
                ),
              ),
            if (_offset > 0 || _overview?['has_more'] == true)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .previousPageTooltip,
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _busy || _offset == 0
                        ? null
                        : () => _load(_offset - 50),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _busy || _overview?['has_more'] != true
                        ? null
                        : () => _load(_offset + 50),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  Widget _expenseReport(AppLocalizations text, String locale) {
    final categories = (_overview?['expense_categories'] as List?)
        ?.cast<Map<String, dynamic>>();
    final totals = <String, BigInt>{};
    for (final item in categories ?? const <Map<String, dynamic>>[]) {
      final currency = item['currency'] as String;
      final amount = BigInt.parse(item['amount_minor'] as String);
      totals.update(currency, (sum) => sum + amount, ifAbsent: () => amount);
    }
    return Card(
      child: ExpansionTile(
        controller: _expenseReportController,
        leading: const Icon(Icons.donut_large_outlined),
        title: Text(text.businessExpenseReport),
        children: [
          if (categories == null || categories.isEmpty)
            ListTile(title: Text(text.businessNoExpenses)),
          for (final item in categories ?? const <Map<String, dynamic>>[])
            Builder(
              builder: (context) {
                final currency = item['currency'] as String;
                final category = item['category'] as String;
                final custom = item['custom_category'] as String?;
                final amount = BigInt.parse(item['amount_minor'] as String);
                return ListTile(
                  title: Text(businessCategoryLabel(text, category, custom)),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: LinearProgressIndicator(
                      value: amount.toDouble() / totals[currency]!.toDouble(),
                    ),
                  ),
                  trailing: Text(formatExactMoney(amount, currency, locale)),
                  onTap: _busy
                      ? null
                      : () {
                          _expenseFilter = (
                            code: category,
                            custom: custom,
                            currency: currency,
                          );
                          _expenseReportController.collapse();
                          _load();
                        },
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _fxSummary(AppLocalizations text, String locale) {
    final rows = (_overview!['fx_differences'] as List)
        .cast<Map<String, dynamic>>();
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.currency_exchange),
        title: Text(text.businessFxDifferences),
        children: [
          for (final row in rows)
            ListTile(
              title: Text(
                formatExactMoney(
                  BigInt.parse(row['net_minor'] as String),
                  row['currency'] as String,
                  locale,
                ),
              ),
              subtitle: Text(
                [
                  for (final (label, field) in [
                    (text.businessFxGain, 'gain_minor'),
                    (text.businessFxLoss, 'loss_minor'),
                  ])
                    '$label · ${formatExactMoney(BigInt.parse(row[field] as String), row['currency'] as String, locale)}',
                  if ((row['unvalued'] as int) > 0)
                    '${text.businessFxUnvalued} · ${row['unvalued']}',
                ].join('\n'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _payoutSummary(AppLocalizations text, String locale) {
    final totals = (_overview?['payouts'] as List?)
        ?.cast<Map<String, dynamic>>();
    String summary(String field) {
      if (totals == null) return '—';
      final amounts = [
        for (final total in totals)
          formatExactMoney(
            BigInt.parse(total[field] as String),
            total['currency'] as String,
            locale,
          ),
      ];
      return amounts.isEmpty ? '—' : amounts.join(' · ');
    }

    return Card(
      child: ListTile(
        leading: const Icon(Icons.payments_outlined),
        title: Text(text.payoutsTitle),
        subtitle: Text(
          '${text.businessExpectedPayouts} · ${summary('outstanding_minor')}\n'
          '${text.payoutReceivedInPeriod} · ${summary('received_minor')}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : () => setState(() => _showPayouts = true),
      ),
    );
  }

  Widget _summary(
    Map<String, dynamic> total,
    AppLocalizations text,
    String locale,
  ) {
    final theme = Theme.of(context);
    final currency = total['currency'] as String;
    String money(String key) =>
        formatExactMoney(BigInt.parse(total[key] as String), currency, locale);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text.businessProfit, style: theme.textTheme.titleMedium),
            Text(
              money('profit'),
              style: theme.textTheme.headlineMedium?.copyWith(
                color: BigInt.parse(total['profit'] as String).isNegative
                    ? theme.colorScheme.error
                    : snapPositive(theme.brightness),
              ),
            ),
            const SizedBox(height: snapCardGap),
            for (final (key, label) in [
              ('revenue', text.businessRevenue),
              ('expenses', text.financeExpense),
              ('taxes', text.businessTax),
            ])
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(label),
                trailing: Text(money(key)),
              ),
          ],
        ),
      ),
    );
  }
}

class _BusinessEntryDialog extends StatefulWidget {
  const _BusinessEntryDialog({
    required this.date,
    required this.request,
    required this.onAccessExpired,
  });

  final DateTime date;
  final BusinessRequest request;
  final VoidCallback onAccessExpired;

  @override
  State<_BusinessEntryDialog> createState() => _BusinessEntryDialogState();
}

class _BusinessEntryDialogState extends State<_BusinessEntryDialog> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _currency = TextEditingController(text: 'USD');
  final _amount = TextEditingController();
  final _customCategory = TextEditingController();
  String? _category;
  Map<String, dynamic>? _account;
  final _id = newLedgerId();
  late DateTime _date = widget.date;
  _BusinessKind _kind = _BusinessKind.revenue;
  bool _busy = false;
  bool _failed = false;

  String get _currencyCode => _currency.text.trim().toUpperCase();

  @override
  void dispose() {
    _description.dispose();
    _currency.dispose();
    _amount.dispose();
    _customCategory.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.request(
        'business/entries',
        payload: {
          'id': _id,
          'kind': _kind.name,
          'currency': _currencyCode,
          'amount_minor': minorUnits(_amount.text, _currencyCode),
          'booked_on': businessDate(_date),
          'description': _description.text.trim(),
          if (_account != null) 'account_id': _account!['id'],
          if (_kind == _BusinessKind.expense)
            ...expenseCategoryPayload((
              code: _category,
              custom: _customCategory.text,
            )),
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
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectAccount() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final selected = await chooseBusinessAccount(context, widget.request);
      if (!mounted || selected == null) return;
      _account = selected.isEmpty ? null : selected;
      if (_account case final account?) {
        final currency = account['currency'] as String;
        if (_currencyCode != currency) _amount.clear();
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
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final invalid = text.authInvalid;
    return AlertDialog(
      scrollable: true,
      title: Text(text.businessAdd),
      content: IgnorePointer(
        ignoring: _busy,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<_BusinessKind>(
                initialValue: _kind,
                items: [
                  for (final kind in _BusinessKind.values)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(kind.label(text)),
                    ),
                ],
                onChanged: (value) => setState(() => _kind = value!),
              ),
              if (_kind == _BusinessKind.expense)
                BusinessCategoryField(
                  code: _category,
                  custom: _customCategory,
                  enabled: !_busy,
                  onChanged: (value) => setState(() => _category = value),
                ),
              TextFormField(
                controller: _description,
                maxLength: 160,
                decoration: InputDecoration(labelText: text.operationNote),
                validator: (_) =>
                    _description.text.trim().isEmpty ? invalid : null,
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _selectAccount,
                icon: const Icon(Icons.account_balance_outlined),
                label: Text(
                  _account?['name'] as String? ?? text.businessWithoutAccount,
                ),
              ),
              TextFormField(
                controller: _currency,
                readOnly: _account != null,
                maxLength: 3,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: text.businessCurrency),
                validator: (_) => RegExp(r'^[A-Z]{3}$').hasMatch(_currencyCode)
                    ? null
                    : invalid,
              ),
              TextFormField(
                controller: _amount,
                decoration: InputDecoration(labelText: text.financeAmount),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (_) =>
                    (minorUnits(_amount.text, _currencyCode) ?? 0) > 0
                    ? null
                    : invalid,
              ),
              TextButton.icon(
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                    initialDate: _date,
                  );
                  if (mounted && date != null) setState(() => _date = date);
                },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                  DateFormat.yMMMd(
                    Localizations.localeOf(context).toLanguageTag(),
                  ).format(_date),
                ),
              ),
              if (_failed)
                Semantics(
                  liveRegion: true,
                  child: Text(text.financeSaveFailed),
                ),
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
