import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'finance_empty_state.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

String _periodLabel(PaymentPeriod period, AppLocalizations text) =>
    switch (period) {
      PaymentPeriod.once => text.paymentOnce,
      PaymentPeriod.daily => text.paymentDaily,
      PaymentPeriod.weekly => text.setupWeekly,
      PaymentPeriod.fortnightly => text.paymentFortnightly,
      PaymentPeriod.monthly => text.setupMonthly,
      PaymentPeriod.quarterly => text.paymentQuarterly,
      PaymentPeriod.semiannual => text.paymentSemiannual,
      PaymentPeriod.yearly => text.paymentYearly,
      PaymentPeriod.custom => text.paymentCustom,
    };

String _categoryLabel(PaymentCategory category, AppLocalizations text) =>
    text.paymentCategoryLabel(category.name);

Future<bool?> openPaymentEditor(
  BuildContext context,
  LocalLedger ledger,
  List<JournalEntry> accounts, {
  List<PlannedPayment> payments = const [],
  PlannedPayment? payment,
  PlannedPayment? draft,
}) {
  final usage = <PaymentCategory, int>{};
  for (final item in payments) {
    usage[item.category] = (usage[item.category] ?? 0) + 1;
  }
  final categories = [...PaymentCategory.values]
    ..sort((a, b) {
      final count = (usage[b] ?? 0).compareTo(usage[a] ?? 0);
      return count != 0 ? count : a.index.compareTo(b.index);
    });
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _PaymentEditor(
        ledger: ledger,
        accounts: accounts,
        categories: categories,
        payment: payment,
        draft: draft,
      ),
    ),
  );
}

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
  });

  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  late Future<LedgerSnapshot?> _snapshot = widget.ledger.read();
  bool _busy = false;

  Future<void> _edit(
    List<JournalEntry> accounts,
    List<PlannedPayment> payments, [
    PlannedPayment? payment,
  ]) async {
    final changed = await openPaymentEditor(
      context,
      widget.ledger,
      accounts,
      payments: payments,
      payment: payment,
    );
    if (changed == true && mounted) _reload();
  }

  void _reload() {
    setState(() {
      _snapshot = widget.ledger.read();
    });
  }

  Future<void> _resolve(
    PlannedPayment payment,
    String currency,
    PaymentAction action,
  ) async {
    if (_busy) return;
    final text = AppLocalizations.of(context)!;
    final title = action == PaymentAction.confirm
        ? text.paymentConfirm
        : text.paymentSkip;
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _PaymentConfirmation(
        title: title,
        payment: payment,
        currency: currency,
        allowAmount: action == PaymentAction.confirm,
        hideAmounts: widget.hideAmounts,
      ),
    );
    if (result == null || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.ledger.resolvePayment(payment, action, amountMinor: result);
      if (mounted) _reload();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text.financeSaveFailed)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = calendarDay(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text(text.plannedPayments)),
      body: SafeArea(
        child: FutureBuilder<LedgerSnapshot?>(
          future: _snapshot,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: _reload,
                  child: Text(text.financeRefresh),
                ),
              );
            }
            if (!snapshot.hasData &&
                snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            final accounts = snapshot.data?.accounts ?? [];
            final byId = {for (final row in accounts) row['id']: row};
            final active = accounts
                .where((row) => row['archived'] != true)
                .toList();
            final payments = [...?snapshot.data?.payments]
              ..sort((a, b) {
                if (a.archived != b.archived) return a.archived ? 1 : -1;
                return a.due.compareTo(b.due);
              });
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (!(active.isNotEmpty) || payments.isEmpty)
                  FinanceEmptyState(
                    icon: Icons.event_note_outlined,
                    title: (active.isNotEmpty)
                        ? text.firstPaymentTitle
                        : text.firstAccountTitle,
                    description: (active.isNotEmpty)
                        ? text.paymentsEmpty
                        : text.paymentNeedsAccount,
                    actionLabel: (active.isNotEmpty)
                        ? text.paymentAdd
                        : text.financeAddAccount,
                    onAction: (active.isNotEmpty)
                        ? _busy
                              ? null
                              : () => _edit(accounts, payments)
                        : () async {
                            final changed = await openLocalFinanceEditor(
                              context,
                              widget.ledger,
                              account: true,
                            );
                            if (changed == true && mounted) _reload();
                          },
                  )
                else
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _edit(accounts, payments),
                    icon: const Icon(Icons.add),
                    label: Text(text.paymentAdd),
                  ),
                const SizedBox(height: 12),
                for (final payment in payments)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        !payment.archived &&
                                !payment.paused &&
                                payment.due.isBefore(today)
                            ? Icons.warning_amber
                            : Icons.event_note_outlined,
                      ),
                      title: Text(payment.name),
                      subtitle: Text(
                        [
                          DateFormat.yMMMd(locale).format(payment.due),
                          _periodLabel(payment.period, text),
                          _categoryLabel(payment.category, text),
                          if (payment.requiredPayment) text.paymentRequired,
                          if (payment.archived)
                            text.financeArchived
                          else if (payment.paused)
                            text.paymentPaused
                          else if (payment.due.isBefore(today))
                            text.paymentOverdue,
                        ].join(' · '),
                      ),
                      onTap: _busy
                          ? null
                          : () => _edit(accounts, payments, payment),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.hideAmounts
                                ? '••••'
                                : formatMoney(
                                    payment.amountMinor,
                                    byId[payment.accountId]!['currency']
                                        as String,
                                    locale,
                                  ),
                          ),
                          if (!payment.archived && !payment.paused)
                            PopupMenuButton<PaymentAction>(
                              enabled: !_busy,
                              onSelected: (action) => _resolve(
                                payment,
                                byId[payment.accountId]!['currency'] as String,
                                action,
                              ),
                              itemBuilder: (context) => [
                                if (byId[payment.accountId]!['archived'] !=
                                    true)
                                  PopupMenuItem(
                                    value: PaymentAction.confirm,
                                    child: Text(text.paymentConfirm),
                                  ),
                                PopupMenuItem(
                                  value: PaymentAction.skip,
                                  child: Text(text.paymentSkip),
                                ),
                              ],
                            ),
                        ],
                      ),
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

class _PaymentConfirmation extends StatefulWidget {
  const _PaymentConfirmation({
    required this.title,
    required this.payment,
    required this.currency,
    required this.allowAmount,
    required this.hideAmounts,
  });
  final String title;
  final PlannedPayment payment;
  final String currency;
  final bool allowAmount;
  final bool hideAmounts;

  @override
  State<_PaymentConfirmation> createState() => _PaymentConfirmationState();
}

class _PaymentConfirmationState extends State<_PaymentConfirmation> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: moneyInput(widget.payment.amountMinor, widget.currency),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.payment.name),
            if (widget.allowAmount)
              TextFormField(
                controller: _amount,
                obscureText: widget.hideAmounts,
                decoration: InputDecoration(
                  labelText: text.financeAmount,
                  suffixText: widget.currency,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (value) =>
                    (minorUnits(value ?? '', widget.currency) ?? 0) <= 0
                    ? text.authInvalid
                    : null,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(text.close),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(
                context,
                widget.allowAmount
                    ? minorUnits(_amount.text, widget.currency)
                    : widget.payment.amountMinor,
              );
            }
          },
          child: Text(widget.title),
        ),
      ],
    );
  }
}

class _PaymentEditor extends StatefulWidget {
  const _PaymentEditor({
    required this.ledger,
    required this.accounts,
    required this.categories,
    this.payment,
    this.draft,
  });
  final LocalLedger ledger;
  final List<JournalEntry> accounts;
  final List<PaymentCategory> categories;
  final PlannedPayment? payment;
  final PlannedPayment? draft;

  @override
  State<_PaymentEditor> createState() => _PaymentEditorState();
}

class _PaymentEditorState extends State<_PaymentEditor> {
  final _form = GlobalKey<FormState>();
  PlannedPayment? get _initial => widget.payment ?? widget.draft;
  late final _name = TextEditingController(text: _initial?.name);
  late final _amount = TextEditingController(
    text: _initial == null
        ? null
        : moneyInput(_initial!.amountMinor, _currency),
  );
  late final _interval = TextEditingController(
    text: (_initial?.intervalDays ?? 1).toString(),
  );
  late final _id = widget.payment?.id ?? newLedgerId();
  late String _account =
      _initial?.accountId ??
      widget.accounts.firstWhere((row) => row['archived'] != true)['id']
          as String;
  late DateTime _due = _initial?.due ?? calendarDay(DateTime.now());
  late PaymentPeriod _period = _initial?.period ?? PaymentPeriod.monthly;
  late bool _required = _initial?.requiredPayment ?? true;
  late bool _include = _initial?.includeInBudget ?? true;
  late PaymentCategory _category = _initial?.category ?? PaymentCategory.other;
  late bool _paused = _initial?.paused ?? false;
  late bool _archived = _initial?.archived ?? false;
  bool _saving = false;
  bool _failed = false;
  bool _limited = false;

  String get _currency =>
      widget.accounts.firstWhere((row) => row['id'] == _account)['currency']
          as String;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final initial = DateTime(_due.year, _due.month, _due.day);
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(_due.year > 2199 ? _due.year : 2199, 12, 31),
    );
    if (date != null && mounted) setState(() => _due = calendarDay(date));
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failed = false;
      _limited = false;
    });
    final previous = widget.payment;
    try {
      await widget.ledger.savePayment(
        PlannedPayment(
          id: _id,
          name: _name.text.trim(),
          accountId: _account,
          amountMinor: minorUnits(_amount.text, _currency)!,
          due: _due,
          anchorDay: _initial?.due == _due ? _initial!.anchorDay : _due.day,
          period: _period,
          intervalDays: _period == PaymentPeriod.custom
              ? int.parse(_interval.text)
              : 1,
          requiredPayment: _required,
          category: _category,
          paused: _paused,
          includeInBudget: _include,
          archived: _archived,
        ),
        expectedRevision: previous?.revision,
      );
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _limited = error == LedgerInvalid.freeTier;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Text(
          widget.payment == null ? text.newPaymentTitle : text.paymentEdit,
        ),
      ),
      body: SafeArea(
        child: Theme(
          data: theme.copyWith(
            inputDecorationTheme: InputDecorationThemeData(
              filled: true,
              fillColor: theme.colorScheme.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Center(
                  child: CircleAvatar(
                    radius: 32,
                    backgroundColor: theme.colorScheme.secondaryContainer,
                    child: Icon(switch (_category) {
                      PaymentCategory.internet => Icons.wifi,
                      PaymentCategory.mobile => Icons.smartphone_outlined,
                      PaymentCategory.rent => Icons.home_outlined,
                      _ => Icons.event_note_outlined,
                    }, size: 30),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  maxLength: 100,
                  enabled: !_saving,
                  decoration: InputDecoration(labelText: text.setupName),
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? text.authInvalid : null,
                ),
                TextFormField(
                  controller: _amount,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: text.financeAmount,
                    suffixText: _currency,
                  ),
                  validator: (value) =>
                      (minorUnits(value ?? '', _currency) ?? 0) <= 0
                      ? text.authInvalid
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<PaymentCategory>(
                  isExpanded: true,
                  initialValue: _category,
                  decoration: InputDecoration(labelText: text.paymentCategory),
                  items: [
                    for (final category in widget.categories)
                      DropdownMenuItem(
                        value: category,
                        child: Text(_categoryLabel(category, text)),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _category = value!),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<PaymentPeriod>(
                  isExpanded: true,
                  initialValue: _period,
                  decoration: InputDecoration(labelText: text.setupFrequency),
                  items: [
                    for (final period in PaymentPeriod.values)
                      DropdownMenuItem(
                        value: period,
                        child: Text(_periodLabel(period, text)),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _period = value!),
                ),
                if (_period == PaymentPeriod.custom)
                  TextFormField(
                    controller: _interval,
                    enabled: !_saving,
                    maxLength: 4,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: text.paymentEveryDays,
                    ),
                    validator: (input) {
                      final value = int.tryParse(input ?? '') ?? 0;
                      return value < 1 || value > 3650
                          ? text.authInvalid
                          : null;
                    },
                  ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    title: Text(text.paymentDue),
                    subtitle: Text(DateFormat.yMMMd(locale).format(_due)),
                    trailing: const Icon(Icons.calendar_today_outlined),
                    onTap: _saving ? null : _pickDate,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _account,
                  decoration: InputDecoration(labelText: text.authAccount),
                  items: [
                    for (final row in widget.accounts)
                      if (row['archived'] != true ||
                          row['id'] == widget.payment?.accountId)
                        DropdownMenuItem(
                          value: row['id'] as String,
                          child: Text('${row['name']} · ${row['currency']}'),
                        ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          final currency = _currency;
                          _account = value!;
                          if (currency != _currency) _amount.clear();
                        }),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(text.paymentRequired),
                        value: _required,
                        onChanged: _saving
                            ? null
                            : (value) =>
                                  setState(() => _required = value ?? false),
                      ),
                      CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(text.financeForBudget),
                        value: _include,
                        onChanged: _saving
                            ? null
                            : (value) =>
                                  setState(() => _include = value ?? false),
                      ),
                      if (widget.payment != null)
                        CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(text.paymentPaused),
                          value: _paused,
                          onChanged: _saving
                              ? null
                              : (value) =>
                                    setState(() => _paused = value ?? false),
                        ),
                      if (widget.payment != null)
                        CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(text.financeArchived),
                          value: _archived,
                          onChanged: _saving
                              ? null
                              : (value) =>
                                    setState(() => _archived = value ?? false),
                        ),
                    ],
                  ),
                ),
                if (_failed)
                  Text(_limited ? text.plusFreeLimit : text.financeSaveFailed),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(text.financeSave),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
