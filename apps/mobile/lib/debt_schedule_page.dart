import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'debt.dart';
import 'debt_schedule.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'planned_payment.dart';

class DebtSchedulePage extends StatefulWidget {
  const DebtSchedulePage({
    super.key,
    required this.debt,
    required this.ledger,
    required this.hideAmounts,
  });

  final Debt debt;
  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<DebtSchedulePage> createState() => _DebtSchedulePageState();
}

class _DebtSchedulePageState extends State<DebtSchedulePage> {
  late List<DebtInstallment> _rows = [
    ...widget.debt.schedule,
    if (widget.debt.schedule.isEmpty && widget.debt.due != null)
      DebtInstallment(
        widget.debt.due!,
        widget.debt.duePrincipalMinor,
        widget.debt.dueCostsMinor,
      ),
  ];
  bool _busy = false;
  bool _failed = false;
  bool _changed = false;

  Future<void> _terms({DebtInstallment? edit, LoanMethod? method}) async {
    final results = await showModalBottomSheet<List<DebtInstallment>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) =>
          _TermsForm(debt: widget.debt, edit: edit, method: method),
    );
    if (!mounted || results == null) return;
    setState(() {
      _rows = [
        if (method == null) ..._rows.where((row) => row != edit),
        ...results,
      ]..sort((a, b) => a.date.compareTo(b.date));
      _changed = true;
      _failed = false;
    });
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.ledger.saveDebtSchedule(widget.debt, _rows);
      if (mounted) Navigator.pop(context);
    } on Exception {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final debt = widget.debt;
    final editable = !debt.archived && !_busy;
    String money(BigInt amount) => widget.hideAmounts
        ? '•••• ${debt.currency}'
        : formatExactMoney(amount, debt.currency, locale);
    return Scaffold(
      appBar: AppBar(title: Text(text.debtSchedule)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(debt.name, style: Theme.of(context).textTheme.titleLarge),
          if (_rows.isNotEmpty)
            Text('${text.scheduleLastDate} · ${dates.format(_rows.last.date)}'),
          if (!debt.archived) ...[
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: editable
                      ? () => _terms(method: LoanMethod.annuity)
                      : null,
                  child: Text(text.loanAnnuity),
                ),
                TextButton(
                  onPressed: editable
                      ? () => _terms(method: LoanMethod.differentiated)
                      : null,
                  child: Text(text.loanDifferentiated),
                ),
                TextButton(
                  onPressed: editable ? () => _terms() : null,
                  child: Text(text.scheduleAddPayment),
                ),
              ],
            ),
            Text(text.scheduleEstimate),
          ],
          for (final (index, row) in _rows.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(dates.format(row.date)),
              subtitle: Text(
                [
                  '${text.debtPrincipal} · ${money(BigInt.from(row.principal))}',
                  '${text.debtCosts} · ${money(BigInt.from(row.costs))}',
                ].join('\n'),
              ),
              trailing: !editable
                  ? null
                  : IconButton(
                      tooltip: text.debtClearDue,
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => setState(() {
                        _rows.removeAt(index);
                        _changed = true;
                      }),
                    ),
              onTap: editable ? () => _terms(edit: row) : null,
            ),
          if (_failed) Text(text.financeSaveFailed),
          if (!debt.archived)
            FilledButton(
              onPressed: editable && _changed ? _save : null,
              child: Text(text.financeSave),
            ),
        ],
      ),
    );
  }
}

class _TermsForm extends StatefulWidget {
  const _TermsForm({required this.debt, this.edit, this.method});

  final Debt debt;
  final DebtInstallment? edit;
  final LoanMethod? method;

  @override
  State<_TermsForm> createState() => _TermsFormState();
}

class _TermsFormState extends State<_TermsForm> {
  late DateTime _date =
      widget.edit?.date ?? widget.debt.due ?? calendarDay(DateTime.now());
  late final _first = TextEditingController(
    text: widget.edit == null
        ? ''
        : moneyInput(widget.edit!.principal, widget.debt.currency),
  );
  late final _second = TextEditingController(
    text: widget.edit == null
        ? ''
        : moneyInput(widget.edit!.costs, widget.debt.currency),
  );
  bool _invalid = false;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2300, 12, 31),
    );
    if (date != null && mounted) setState(() => _date = calendarDay(date));
  }

  void _apply() {
    try {
      final method = widget.method;
      final List<DebtInstallment> installments;
      if (method != null) {
        installments = calculateDebtSchedule(
          principal: widget.debt.outstandingMinor,
          annualBasisPoints: minorUnits(_second.text.trim(), 'USD') ?? -1,
          months: int.tryParse(_first.text.trim()) ?? 0,
          firstDue: _date,
          method: method,
        );
      } else {
        final currency = widget.debt.currency;
        final principal = minorUnits(
          _first.text.trim().isEmpty ? '0' : _first.text,
          currency,
        );
        final costs = minorUnits(
          _second.text.trim().isEmpty ? '0' : _second.text,
          currency,
        );
        if (principal == null ||
            principal < 0 ||
            costs == null ||
            costs < 0 ||
            principal + costs == 0) {
          throw ArgumentError('Invalid installment');
        }
        installments = [DebtInstallment(_date, principal, costs)];
      }
      Navigator.pop(context, installments);
    } on ArgumentError {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final manual = widget.method == null;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        children: [
          ListTile(
            title: Text(text.paymentDue),
            subtitle: Text(DateFormat.yMMMd(locale).format(_date)),
            onTap: _chooseDate,
          ),
          TextField(
            controller: _first,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: manual ? text.debtPrincipal : text.loanMonths,
            ),
          ),
          TextField(
            controller: _second,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: manual ? text.debtCosts : text.loanAnnualRate,
            ),
          ),
          if (_invalid) Text(text.authInvalid),
          const SizedBox(height: 16),
          FilledButton(onPressed: _apply, child: Text(text.scheduleApply)),
        ],
      ),
    );
  }
}
