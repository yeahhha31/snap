import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'income_source.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

String _kindLabel(IncomeKind kind, AppLocalizations text) => switch (kind) {
  IncomeKind.salary => text.ledgerCategoryLabel('salary'),
  IncomeKind.advance => text.incomeAdvance,
  IncomeKind.freelance => text.ledgerCategoryLabel('freelance'),
  IncomeKind.business => text.ledgerCategoryLabel('business'),
  IncomeKind.extra => text.incomeExtra,
  IncomeKind.irregular => text.incomeIrregular,
  IncomeKind.custom => text.incomeCustom,
};

String _periodLabel(IncomePeriod period, AppLocalizations text) =>
    switch (period) {
      IncomePeriod.weekly => text.setupWeekly,
      IncomePeriod.fortnightly => text.paymentFortnightly,
      IncomePeriod.monthly => text.setupMonthly,
      IncomePeriod.twiceMonthly => text.incomeTwiceMonthly,
      IncomePeriod.irregular => text.incomeIrregular,
      IncomePeriod.custom => text.paymentCustom,
    };

class IncomePage extends StatefulWidget {
  const IncomePage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
  });

  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<IncomePage> createState() => _IncomePageState();
}

class _IncomePageState extends State<IncomePage> {
  late Future<LedgerSnapshot?> _data = widget.ledger.read();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    widget.ledger.addListener(_reload);
  }

  @override
  void dispose() {
    widget.ledger.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    final updated = widget.ledger.read();
    setState(() {
      _data = updated;
    });
  }

  Future<void> _edit(LedgerSnapshot snapshot, [IncomeSource? source]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _IncomeEditor(
          ledger: widget.ledger,
          snapshot: snapshot,
          source: source,
        ),
      ),
    );
  }

  Future<void> _apply(Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
    } on Exception {
      if (mounted) {
        final text = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _receive(IncomeSource source, String currency) async {
    final form = GlobalKey<FormState>();
    final text = AppLocalizations.of(context)!;
    var received = source.amountMinor;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.incomeConfirm),
        content: Form(
          key: form,
          child: _amountField(
            context,
            currency,
            initial: widget.hideAmounts ? '' : moneyInput(received, currency),
            save: (amount) => received = amount,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              form.currentState!.save();
              Navigator.pop(context, true);
            },
            child: Text(text.incomeConfirm),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _apply(
        () => widget.ledger.resolveIncome(source, receivedMinor: received),
      );
    }
  }

  Future<void> _postpone(IncomeSource source) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = source.due;
    final current = due == null ? null : DateTime(due.year, due.month, due.day);
    final selected = await showDatePicker(
      context: context,
      initialDate: current != null && current.isAfter(today) ? current : today,
      firstDate: today,
      lastDate: DateTime(today.year + 20),
    );
    if (mounted && selected != null) {
      await _apply(
        () => widget.ledger.resolveIncome(
          source,
          postponeTo: calendarDay(selected),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = calendarDay(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text(text.incomeSources)),
      body: SafeArea(
        child: FutureBuilder(
          future: _data,
          builder: (context, result) {
            if (result.hasError) {
              return Center(
                child: TextButton(
                  onPressed: _reload,
                  child: Text(text.financeRefresh),
                ),
              );
            }
            if (result.connectionState == ConnectionState.waiting &&
                !result.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final snapshot = result.data;
            final accounts = {
              for (final account
                  in snapshot?.accounts ?? const <JournalEntry>[])
                if (account['archived'] != true) account['id']: account,
            };
            final sources = snapshot?.incomeSources ?? [];
            final totals = MonthlyActivity(
              snapshot?.accounts ?? const [],
              snapshot?.operations ?? const [],
              DateTime.now(),
            ).totals;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                for (final item in totals.entries)
                  if (item.value.income > BigInt.zero)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(text.incomeThisMonth),
                            const SizedBox(height: 8),
                            Text(
                              widget.hideAmounts
                                  ? '•••• ${item.key}'
                                  : formatExactMoney(
                                      item.value.income,
                                      item.key,
                                      locale,
                                    ),
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                if (accounts.isEmpty) Text(text.incomeNeedsAccount),
                if (accounts.isNotEmpty)
                  FilledButton(
                    onPressed: _saving ? null : () => _edit(snapshot!),
                    child: Text(text.incomeAdd),
                  ),
                for (final source in sources)
                  if (!source.archived)
                    Card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListTile(
                            title: Text(source.name),
                            subtitle: Text(
                              [
                                _kindLabel(source.kind, text),
                                if (source.due case final date?)
                                  DateFormat.yMMMd(locale).format(date),
                                if (source.remind &&
                                    source.due != null &&
                                    !source.due!.isAfter(today))
                                  text.incomeAwaiting,
                                if (accounts[source.accountId] == null)
                                  text.financeArchived,
                              ].join(' · '),
                            ),
                            trailing: Text(
                              switch (accounts[source.accountId]?['currency']) {
                                final String currency =>
                                  widget.hideAmounts
                                      ? '•••• $currency'
                                      : formatMoney(
                                          source.amountMinor,
                                          currency,
                                          locale,
                                        ),
                                _ => '—',
                              },
                            ),
                            onTap: _saving || accounts.isEmpty
                                ? null
                                : () => _edit(snapshot!, source),
                          ),
                          if (accounts[source.accountId]?['currency']
                              case final String currency)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                              child: Wrap(
                                spacing: 6,
                                children: [
                                  TextButton(
                                    onPressed: _saving
                                        ? null
                                        : () => _receive(source, currency),
                                    child: Text(text.incomeConfirm),
                                  ),
                                  TextButton(
                                    onPressed: _saving
                                        ? null
                                        : () => _postpone(source),
                                    child: Text(text.incomePostpone),
                                  ),
                                  if (source.due != null)
                                    TextButton(
                                      onPressed: _saving
                                          ? null
                                          : () => _apply(
                                              () => widget.ledger.resolveIncome(
                                                source,
                                              ),
                                            ),
                                      child: Text(text.incomeSkip),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

TextFormField _amountField(
  BuildContext context,
  String currency, {
  required String initial,
  required ValueChanged<int> save,
  Key? key,
}) {
  final text = AppLocalizations.of(context)!;
  return TextFormField(
    key: key,
    initialValue: initial,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: text.incomeNetAmount,
      suffixText: currency,
    ),
    validator: (value) {
      final amount = minorUnits(value ?? '', currency);
      return amount == null || amount <= 0 ? text.financeSaveFailed : null;
    },
    onSaved: (value) => save(minorUnits(value!, currency)!),
  );
}

class _IncomeEditor extends StatefulWidget {
  const _IncomeEditor({
    required this.ledger,
    required this.snapshot,
    this.source,
  });

  final LocalLedger ledger;
  final LedgerSnapshot snapshot;
  final IncomeSource? source;

  @override
  State<_IncomeEditor> createState() => _IncomeEditorState();
}

class _IncomeEditorState extends State<_IncomeEditor> {
  final _form = GlobalKey<FormState>();
  late final _accounts = {
    for (final row in widget.snapshot.accounts)
      if (row['archived'] != true) row['id'] as String: row,
  };
  late String _account = _accounts.containsKey(widget.source?.accountId)
      ? widget.source!.accountId
      : _accounts.keys.first;
  late IncomeKind _kind = widget.source?.kind ?? IncomeKind.salary;
  late IncomePeriod _period = widget.source?.period ?? IncomePeriod.monthly;
  late DateTime? _date = widget.source == null
      ? calendarDay(DateTime.now())
      : widget.source?.due;
  late int _anchor = widget.source?.anchorDay ?? _date!.day;
  late int _second = widget.source?.secondDay ?? (_date?.day == 15 ? 28 : 15);
  late int _interval = widget.source?.intervalDays ?? 30;
  late String? _salary = widget.source?.salaryId;
  late bool _budget = widget.source?.includeInBudget ?? true;
  late bool _remind = widget.source?.remind ?? true;
  late bool _automatic = widget.source?.automatic ?? false;
  late String _name = widget.source?.name ?? '';
  late int _amount = widget.source?.amountMinor ?? 0;
  bool _saving = false;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = _date ?? calendarDay(now);
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(now.year - 20),
      lastDate: DateTime(now.year + 20),
    );
    if (!mounted || date == null) return;
    setState(() {
      _date = calendarDay(date);
      if (_period != IncomePeriod.twiceMonthly) _anchor = date.day;
    });
  }

  Future<void> _save({bool archive = false}) async {
    if (_saving || !_form.currentState!.validate()) return;
    _form.currentState!.save();
    setState(() => _saving = true);
    try {
      await widget.ledger.saveIncomeSource(
        IncomeSource(
          id: widget.source?.id ?? newLedgerId(),
          name: _name.trim(),
          accountId: _account,
          amountMinor: _amount,
          kind: _kind,
          period: _period,
          due: _date,
          anchorDay: _anchor,
          secondDay: _second,
          intervalDays: _interval,
          salaryId: _kind == IncomeKind.advance ? _salary : null,
          includeInBudget: _budget,
          remind: _remind,
          automatic: _automatic,
          archived: archive,
        ),
        expectedRevision: widget.source?.revision,
      );
      if (mounted) Navigator.pop(context);
    } on Exception {
      if (!mounted) return;
      final text = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      setState(() => _saving = false);
    }
  }

  Widget _number(
    String label,
    int current,
    int limit,
    ValueChanged<int> save,
  ) => TextFormField(
    initialValue: current.toString(),
    decoration: InputDecoration(labelText: label),
    keyboardType: TextInputType.number,
    validator: (value) {
      final number = int.tryParse(value ?? '');
      return number == null || number < 1 || number > limit
          ? AppLocalizations.of(context)!.financeSaveFailed
          : null;
    },
    onSaved: (value) => save(int.tryParse(value ?? '') ?? current),
  );

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final currency = _accounts[_account]!['currency'] as String;
    final salaries = widget.snapshot.incomeSources.where(
      (item) =>
          item.id != widget.source?.id &&
          item.kind == IncomeKind.salary &&
          (!item.archived || item.id == _salary),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.source == null ? text.incomeAdd : text.incomeSources,
        ),
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextFormField(
                initialValue: _name,
                decoration: InputDecoration(labelText: text.operationTitle),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : text.financeSaveFailed,
                onSaved: (value) => _name = value!,
              ),
              DropdownButtonFormField<String>(
                initialValue: _account,
                decoration: InputDecoration(labelText: text.authAccount),
                items: [
                  for (final row in _accounts.entries)
                    DropdownMenuItem(
                      value: row.key,
                      child: Text(
                        "${row.value['name']} · ${row.value['currency']}",
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    if (_accounts[value]!['currency'] != currency) _amount = 0;
                    _account = value;
                  });
                },
              ),
              _amountField(
                context,
                currency,
                key: ValueKey(currency),
                initial: _amount == 0 ? '' : moneyInput(_amount, currency),
                save: (value) => _amount = value,
              ),
              DropdownButtonFormField<IncomeKind>(
                initialValue: _kind,
                decoration: InputDecoration(labelText: text.paymentCategory),
                items: [
                  for (final kind in IncomeKind.values)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(_kindLabel(kind, text)),
                    ),
                ],
                onChanged: (value) => setState(() => _kind = value ?? _kind),
              ),
              if (_kind == IncomeKind.advance && salaries.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _salary ?? '',
                  decoration: InputDecoration(
                    labelText: text.incomeLinkedSalary,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(text.ledgerCategoryLabel('none')),
                    ),
                    for (final item in salaries)
                      DropdownMenuItem(value: item.id, child: Text(item.name)),
                  ],
                  onChanged: (value) =>
                      setState(() => _salary = value == '' ? null : value),
                ),
              DropdownButtonFormField<IncomePeriod>(
                initialValue: _period,
                decoration: InputDecoration(labelText: text.setupFrequency),
                items: [
                  for (final period in IncomePeriod.values)
                    DropdownMenuItem(
                      value: period,
                      child: Text(_periodLabel(period, text)),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _period = value ?? _period),
              ),
              if (_period == IncomePeriod.twiceMonthly) ...[
                _number(
                  text.incomeFirstDay,
                  _anchor,
                  31,
                  (value) => _anchor = value,
                ),
                _number(
                  text.incomeSecondDay,
                  _second,
                  31,
                  (value) => _second = value,
                ),
              ],
              if (_period == IncomePeriod.custom)
                _number(
                  text.paymentEveryDays,
                  _interval,
                  3650,
                  (value) => _interval = value,
                ),
              ListTile(
                title: Text(text.incomeNextDate),
                subtitle: Text(
                  _date == null
                      ? _periodLabel(IncomePeriod.irregular, text)
                      : DateFormat.yMMMd(locale).format(_date!),
                ),
                leading: const Icon(Icons.event_outlined),
                onTap: _pickDate,
              ),
              Card(
                child: Column(
                  children: [
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(text.incomeAuto),
                      subtitle: !widget.ledger.canUsePlus
                          ? const Text('Snap Plus')
                          : null,
                      value: widget.ledger.canUsePlus && _automatic,
                      onChanged: !widget.ledger.canUsePlus
                          ? null
                          : (value) =>
                                setState(() => _automatic = value ?? false),
                    ),
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(text.incomeBudget),
                      value: _budget,
                      onChanged: (value) =>
                          setState(() => _budget = value ?? false),
                    ),
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(text.incomeRemind),
                      value: _remind,
                      onChanged: (value) =>
                          setState(() => _remind = value ?? false),
                    ),
                  ],
                ),
              ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(text.financeSave),
              ),
              if (widget.source != null)
                TextButton(
                  onPressed: _saving ? null : () => _save(archive: true),
                  child: Text(text.incomeArchive),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
