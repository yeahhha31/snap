import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'advanced_activity.dart';
import 'auth_client.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_payouts.dart';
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
  });

  final BusinessRequest request;
  final VoidCallback onBack;
  final VoidCallback onAccessExpired;

  @override
  State<SnapBusinessPage> createState() => _SnapBusinessPageState();
}

class _SnapBusinessPageState extends State<SnapBusinessPage> {
  ActivityPeriod _period = ActivityPeriod.month;
  DateTimeRange? _custom;
  Map<String, dynamic>? _overview;
  bool _busy = false;
  bool _failed = false;
  int _offset = 0;
  bool _showPayouts = false;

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
    final result = await widget.request(
      'business/overview',
      payload: {
        'since': businessDate(window.from),
        'through': businessDate(window.through),
        'offset': offset,
      },
    );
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
          const SizedBox(height: snapCardGap),
          FilledButton.icon(
            onPressed: _busy ? null : _record,
            icon: const Icon(Icons.add),
            label: Text(text.businessAdd),
          ),
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(text.businessEntries, style: theme.textTheme.titleLarge),
            for (final row in rows)
              Card(
                child: ListTile(
                  title: Text(row['description'] as String),
                  subtitle: Text(
                    [
                      _BusinessKind.values
                          .byName(row['kind'] as String)
                          .label(text),
                      dates.format(DateTime.parse(row['booked_on'] as String)),
                      formatMoney(
                        row['amount_minor'] as int,
                        row['currency'] as String,
                        locale,
                      ),
                    ].join(' · '),
                  ),
                  trailing: IconButton(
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
              TextFormField(
                controller: _description,
                maxLength: 160,
                decoration: InputDecoration(labelText: text.operationNote),
                validator: (_) =>
                    _description.text.trim().isEmpty ? invalid : null,
              ),
              TextFormField(
                controller: _currency,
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
