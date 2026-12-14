import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'debt.dart';
import 'debt_schedule_page.dart';
import 'debt_schedule.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

Future<void> openDebtEditor(
  BuildContext context,
  LocalLedger ledger,
  LedgerSnapshot snapshot, {
  Debt? debt,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _DebtEditor(ledger: ledger, snapshot: snapshot, debt: debt),
  ),
);

class DebtsPage extends StatefulWidget {
  const DebtsPage({super.key, required this.ledger, this.hideAmounts = false});

  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends State<DebtsPage> {
  late Future<LedgerSnapshot?> _snapshot = widget.ledger.read();

  void _reload() {
    final snapshot = widget.ledger.read();
    setState(() {
      _snapshot = snapshot;
    });
  }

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

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final today = calendarDay(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text(text.debtsTitle)),
      body: FutureBuilder<LedgerSnapshot?>(
        future: _snapshot,
        builder: (context, result) {
          if (result.connectionState == ConnectionState.waiting &&
              !result.hasData) {
            return const LinearProgressIndicator();
          }
          if (result.hasError) {
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: Text(text.financeRefresh),
              ),
            );
          }
          final snapshot = result.data;
          final accounts = snapshot?.accounts ?? [];
          final canAdd = accounts.any((row) => row['archived'] != true);
          final debts = snapshot?.debts ?? [];
          final totals = <String, ({BigInt original, BigInt remaining})>{};
          for (final debt in debts.where(
            (debt) => !debt.archived && !debt.moneyLent,
          )) {
            final last = totals[debt.currency];
            totals[debt.currency] = (
              original:
                  (last?.original ?? BigInt.zero) +
                  BigInt.from(debt.originalMinor),
              remaining:
                  (last?.remaining ?? BigInt.zero) +
                  BigInt.from(debt.outstandingMinor),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              for (final total in totals.entries)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(text.debtRemaining),
                        const SizedBox(height: 6),
                        Text(
                          widget.hideAmounts
                              ? '•••• ${total.key}'
                              : formatExactMoney(
                                  total.value.remaining,
                                  total.key,
                                  locale,
                                ),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        if (!widget.hideAmounts &&
                            total.value.original > BigInt.zero) ...[
                          const SizedBox(height: 10),
                          Builder(
                            builder: (context) {
                              final paid =
                                  total.value.original - total.value.remaining;
                              final progress =
                                  (paid.toDouble() /
                                          total.value.original.toDouble())
                                      .clamp(0.0, 1.0);
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  LinearProgressIndicator(
                                    value: progress,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${text.debtRepaid} · ${NumberFormat.percentPattern(locale).format(progress)}',
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (!(canAdd) || debts.isEmpty)
                FinanceEmptyState(
                  icon: Icons.request_quote_outlined,
                  title: (canAdd)
                      ? text.firstDebtTitle
                      : text.firstAccountTitle,
                  description: (canAdd)
                      ? text.firstDebtDescription
                      : text.debtNeedsAccount,
                  actionLabel: (canAdd) ? text.debtAdd : text.financeAddAccount,
                  onAction: (canAdd)
                      ? () => openDebtEditor(context, widget.ledger, snapshot!)
                      : () async {
                          await openLocalFinanceEditor(
                            context,
                            widget.ledger,
                            account: true,
                          );
                        },
                )
              else
                FilledButton.icon(
                  onPressed: () =>
                      openDebtEditor(context, widget.ledger, snapshot!),
                  icon: const Icon(Icons.add),
                  label: Text(text.debtAdd),
                ),
              for (final archived in [false, true]) ...[
                if (archived && debts.any((debt) => debt.archived))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      text.financeArchived,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                for (final debt in debts.where(
                  (debt) => debt.archived == archived,
                ))
                  Card(
                    child: ListTile(
                      title: Text(debt.name),
                      subtitle: Text(
                        [
                          text.debtTypeLabel(debt.type.name),
                          if (debt.counterparty.isNotEmpty) debt.counterparty,
                          if (debt.isSettled) text.debtSettled,
                          if (scheduledPayoff(
                                debt.schedule,
                                debt.outstandingMinor,
                              )
                              case final DateTime payoff when !debt.isSettled)
                            '${text.debtPayoffDate} · ${dates.format(payoff)}',
                          if (debt.due case final due?) ...[
                            if (due.isBefore(today) && !debt.archived)
                              text.paymentOverdue,
                            dates.format(due),
                          ],
                        ].join(' · '),
                      ),
                      trailing: Text(
                        widget.hideAmounts
                            ? '•••• ${debt.currency}'
                            : formatMoney(
                                debt.outstandingMinor,
                                debt.currency,
                                locale,
                              ),
                      ),
                      onTap: () => _details(debt, snapshot!),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _details(Debt debt, LedgerSnapshot snapshot) async {
    final text = AppLocalizations.of(context)!;
    final activeAccount = snapshot.accounts.any(
      (row) => row['id'] == debt.accountId && row['archived'] != true,
    );
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (debt.note.isNotEmpty) ListTile(title: Text(debt.note)),
            ListTile(
              leading: const Icon(Icons.calendar_month_outlined),
              title: Text(text.debtSchedule),
              onTap: () => Navigator.pop(context, 'schedule'),
            ),
            if (!debt.archived && !debt.isSettled && activeAccount)
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(debt.moneyLent ? text.debtReceive : text.debtRepay),
                onTap: () => Navigator.pop(context, 'settle'),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(text.debtEdit),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await openDebtEditor(context, widget.ledger, snapshot, debt: debt);
    } else if (action == 'schedule') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => DebtSchedulePage(
            debt: debt,
            ledger: widget.ledger,
            hideAmounts: widget.hideAmounts,
          ),
        ),
      );
    } else if (action == 'settle') {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _RepaymentEditor(ledger: widget.ledger, debt: debt),
        ),
      );
    }
  }
}

class _DebtEditor extends StatefulWidget {
  const _DebtEditor({required this.ledger, required this.snapshot, this.debt});

  final LocalLedger ledger;
  final LedgerSnapshot snapshot;
  final Debt? debt;

  @override
  State<_DebtEditor> createState() => _DebtEditorState();
}

class _DebtEditorState extends State<_DebtEditor> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.debt?.id ?? newLedgerId();
  late final _name = TextEditingController(text: widget.debt?.name);
  late final _counterparty = TextEditingController(
    text: widget.debt?.counterparty,
  );
  late final _note = TextEditingController(text: widget.debt?.note);
  late final _original = _controller(widget.debt?.originalMinor);
  late final _outstanding = _controller(widget.debt?.outstandingMinor);
  late final _duePrincipal = _controller(widget.debt?.duePrincipalMinor);
  late final _dueCosts = _controller(widget.debt?.dueCostsMinor);
  late final _accounts = widget.snapshot.accounts.where((row) {
    final previous = widget.debt;
    if (previous == null) return row['archived'] != true;
    return row['currency'] == previous.currency &&
        (row['archived'] != true || row['id'] == previous.accountId);
  }).toList();
  late String _account =
      widget.debt?.accountId ?? _accounts.first['id'] as String;
  late DebtType _type = widget.debt?.type ?? DebtType.loan;
  late DateTime? _due = widget.debt?.due;
  late bool _archived = widget.debt?.archived ?? false;
  bool _fund = false;
  bool _saving = false;
  bool _failed = false;
  bool _limited = false;

  String get _currency =>
      _accounts.firstWhere((row) => row['id'] == _account)['currency']
          as String;

  TextEditingController _controller(int? amount) => TextEditingController(
    text: amount == null ? '' : moneyInput(amount, widget.debt!.currency),
  );

  @override
  void dispose() {
    for (final field in [
      _name,
      _counterparty,
      _original,
      _outstanding,
      _duePrincipal,
      _dueCosts,
      _note,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final day = _due ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(day.year, day.month, day.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2199, 12, 31),
    );
    if (date != null && mounted) setState(() => _due = calendarDay(date));
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final original = minorUnits(_original.text, _currency)!;
    final outstanding =
        widget.debt?.outstandingMinor ??
        (_outstanding.text.trim().isEmpty
            ? original
            : minorUnits(_outstanding.text, _currency)!);
    final duePrincipal = _due == null
        ? 0
        : _optionalAmount(_duePrincipal.text, _currency)!;
    final dueCosts = _due == null
        ? 0
        : _optionalAmount(_dueCosts.text, _currency)!;
    setState(() {
      _saving = true;
      _failed = false;
      _limited = false;
    });
    try {
      await widget.ledger.saveDebt(
        Debt(
          id: _id,
          name: _name.text.trim(),
          type: _type,
          counterparty: _counterparty.text.trim(),
          accountId: _account,
          currency: _currency,
          originalMinor: original,
          outstandingMinor: outstanding,
          due: _due,
          duePrincipalMinor: duePrincipal,
          dueCostsMinor: dueCosts,
          note: _note.text.trim(),
          archived: _archived,
        ),
        expectedRevision: widget.debt?.revision,
        recordFunding: _fund,
      );
      if (mounted) Navigator.pop(context);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
          _limited = error == LedgerInvalid.freeTier;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final types = DebtType.values.where(
      (type) =>
          widget.debt == null ||
          (type == DebtType.lent) == widget.debt!.moneyLent,
    );
    final usedTypes = widget.snapshot.debts.map((debt) => debt.type).toSet();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.debt == null ? text.debtAdd : text.debtEdit),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: text.setupName),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? text.financeSaveFailed : null,
            ),
            DropdownButtonFormField<DebtType>(
              initialValue: _type,
              isExpanded: true,
              decoration: InputDecoration(labelText: text.debtType),
              items: [
                for (final type in [
                  ...types.where(usedTypes.contains),
                  ...types.where((type) => !usedTypes.contains(type)),
                ])
                  DropdownMenuItem(
                    value: type,
                    child: Text(text.debtTypeLabel(type.name)),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _type = value!),
            ),
            TextFormField(
              controller: _counterparty,
              decoration: InputDecoration(labelText: text.debtCounterparty),
            ),
            DropdownButtonFormField<String>(
              initialValue: _account,
              isExpanded: true,
              decoration: InputDecoration(labelText: text.authAccount),
              items: [
                for (final row in _accounts)
                  DropdownMenuItem(
                    value: row['id'] as String,
                    child: Text("${row['name']} · ${row['currency']}"),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _account = value!),
            ),
            _amountField(
              context,
              _original,
              text.debtOriginal,
              _currency,
              required: true,
            ),
            if (widget.debt == null) ...[
              _amountField(
                context,
                _outstanding,
                text.debtOutstanding,
                _currency,
              ),
              SwitchListTile(
                value: _fund,
                title: Text(text.debtFunding),
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _fund = value),
              ),
            ],
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(text.debtNextPayment),
              subtitle: _due == null
                  ? null
                  : Text(DateFormat.yMMMd(locale).format(_due!)),
              trailing: _due == null || widget.debt?.schedule.isNotEmpty == true
                  ? const Icon(Icons.date_range_outlined)
                  : IconButton(
                      tooltip: text.debtClearDue,
                      onPressed: _saving
                          ? null
                          : () => setState(() => _due = null),
                      icon: const Icon(Icons.clear),
                    ),
              onTap: _saving || widget.debt?.schedule.isNotEmpty == true
                  ? null
                  : _pickDate,
            ),
            if (_due != null && widget.debt?.schedule.isNotEmpty != true) ...[
              _amountField(
                context,
                _duePrincipal,
                text.debtPrincipal,
                _currency,
              ),
              _amountField(context, _dueCosts, text.debtCosts, _currency),
            ],
            TextFormField(
              controller: _note,
              decoration: InputDecoration(labelText: text.debtNote),
              maxLines: 3,
            ),
            if (widget.debt != null)
              SwitchListTile(
                value: _archived,
                title: Text(text.financeArchived),
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _archived = value),
              ),
            if (_failed)
              Text(_limited ? text.plusFreeLimit : text.financeSaveFailed),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(text.financeSave),
            ),
          ],
        ),
      ),
    );
  }
}

int? _optionalAmount(String value, String currency) =>
    value.trim().isEmpty ? 0 : minorUnits(value, currency);

Widget _amountField(
  BuildContext context,
  TextEditingController controller,
  String label,
  String currency, {
  bool required = false,
}) => TextFormField(
  controller: controller,
  decoration: InputDecoration(labelText: label, suffixText: currency),
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  validator: (value) {
    final amount = _optionalAmount(value ?? '', currency);
    return amount == null || amount < (required ? 1 : 0)
        ? AppLocalizations.of(context)!.financeSaveFailed
        : null;
  },
);

class _RepaymentEditor extends StatefulWidget {
  const _RepaymentEditor({required this.ledger, required this.debt});

  final LocalLedger ledger;
  final Debt debt;

  @override
  State<_RepaymentEditor> createState() => _RepaymentEditorState();
}

class _RepaymentEditorState extends State<_RepaymentEditor> {
  final _form = GlobalKey<FormState>();
  late final _principal = TextEditingController(
    text: widget.debt.duePrincipalMinor == 0
        ? ''
        : moneyInput(widget.debt.duePrincipalMinor, widget.debt.currency),
  );
  final _interest = TextEditingController();
  final _fee = TextEditingController();
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    _principal.dispose();
    _interest.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    final debt = widget.debt;
    try {
      await widget.ledger.settleDebt(
        debt,
        principalMinor: _optionalAmount(_principal.text, debt.currency)!,
        interestMinor: _optionalAmount(_interest.text, debt.currency)!,
        feeMinor: _optionalAmount(_fee.text, debt.currency)!,
      );
      if (mounted) Navigator.pop(context);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final debt = widget.debt;
    return Scaffold(
      appBar: AppBar(
        title: Text(debt.moneyLent ? text.debtReceive : text.debtRepay),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _amountField(
              context,
              _principal,
              text.debtPrincipal,
              debt.currency,
            ),
            _amountField(context, _interest, text.debtInterest, debt.currency),
            _amountField(context, _fee, text.debtFee, debt.currency),
            if (_failed) Text(text.financeSaveFailed),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(text.financeSave),
            ),
          ],
        ),
      ),
    );
  }
}
