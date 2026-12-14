import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'finance_empty_state.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'local_finance_editor.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';
import 'subscription_details.dart';

const _subscriptionServices = {
  'netflix': 'Netflix',
  'spotify': 'Spotify',
  'appleMusic': 'Apple Music',
  'youtubePremium': 'YouTube Premium',
  'chatgpt': 'ChatGPT',
};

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
  bool subscription = false,
  bool hideAmounts = false,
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
        subscription: subscription,
        hideAmounts: hideAmounts,
      ),
    ),
  );
}

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
    this.subscriptions = false,
  });

  final LocalLedger ledger;
  final bool hideAmounts;
  final bool subscriptions;

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  late Future<LedgerSnapshot?> _snapshot = widget.ledger.read();
  bool _busy = false;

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
      subscription: widget.subscriptions,
      hideAmounts: widget.hideAmounts,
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
    int? amount;
    DateTime? postponeTo;
    if (action == PaymentAction.postpone) {
      final current = payment.due;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final due = DateTime(current.year, current.month, current.day);
      final selected = await showDatePicker(
        context: context,
        initialDate: due.isBefore(today) ? today : due,
        firstDate: today,
        lastDate: DateTime(today.year + 20, 12, 31),
      );
      if (selected == null) return;
      postponeTo = calendarDay(selected);
    } else {
      final title = switch (action) {
        PaymentAction.confirm => text.paymentConfirm,
        PaymentAction.skip => text.paymentSkip,
        PaymentAction.cancel => text.paymentCancel,
        PaymentAction.postpone => text.paymentPostpone,
      };
      amount = await showDialog<int>(
        context: context,
        builder: (_) => _PaymentConfirmation(
          title: title,
          payment: payment,
          currency: currency,
          allowAmount: action == PaymentAction.confirm,
          hideAmounts: widget.hideAmounts,
        ),
      );
      if (amount == null) return;
    }
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.ledger.resolvePayment(
        payment,
        action,
        amountMinor: action == PaymentAction.confirm ? amount : null,
        postponeTo: postponeTo,
      );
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
      appBar: AppBar(
        title: Text(
          widget.subscriptions ? text.subscriptionsTitle : text.plannedPayments,
        ),
      ),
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
            final payments =
                [
                  for (final item
                      in snapshot.data?.payments ?? const <PlannedPayment>[])
                    if ((item.subscription != null) == widget.subscriptions)
                      item,
                ]..sort((a, b) {
                  if (a.archived != b.archived) return a.archived ? 1 : -1;
                  return a.due.compareTo(b.due);
                });
            final end = DateTime.utc(today.year, today.month + 1, 0);
            final planned = <String, BigInt>{};
            for (final payment in payments) {
              final currency = byId[payment.accountId]?['currency'] as String?;
              final occurrences = payment.occurrencesThrough(end);
              if (widget.subscriptions) {
                if (currency != null && !payment.archived && !payment.paused) {
                  planned[currency] =
                      (planned[currency] ?? BigInt.zero) +
                      payment.estimatedAnnualCost();
                }
                continue;
              }
              if (currency == null || occurrences == 0) continue;
              planned[currency] =
                  (planned[currency] ?? BigInt.zero) +
                  BigInt.from(occurrences) * BigInt.from(payment.amountMinor);
            }
            final completed = <Object?, JournalEntry>{};
            for (final operation
                in snapshot.data?.operations ?? const <JournalEntry>[]) {
              final id = operation['planned_payment_id'];
              if (id == null) continue;
              final previous = completed[id];
              if (previous == null ||
                  (operation['occurred_at'] as String).compareTo(
                        previous['occurred_at'] as String,
                      ) >
                      0) {
                completed[id] = operation;
              }
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_busy) const LinearProgressIndicator(),
                for (final item in planned.entries)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.subscriptions
                                ? text.subscriptionsMonthly
                                : text.paymentThisMonth,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.hideAmounts
                                ? '•••• ${item.key}'
                                : formatExactMoney(
                                    item.value,
                                    item.key,
                                    locale,
                                  ),
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          if (widget.subscriptions)
                            Text(
                              text.subscriptionsAnnual(
                                widget.hideAmounts
                                    ? '•••• ${item.key}'
                                    : formatExactMoney(
                                        item.value,
                                        item.key,
                                        locale,
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (!(active.isNotEmpty) || payments.isEmpty)
                  FinanceEmptyState(
                    icon: Icons.event_note_outlined,
                    title: (active.isNotEmpty)
                        ? (widget.subscriptions
                              ? text.subscriptionsTitle
                              : text.firstPaymentTitle)
                        : text.firstAccountTitle,
                    description: (active.isNotEmpty)
                        ? (widget.subscriptions
                              ? text.subscriptionsEmpty
                              : text.paymentsEmpty)
                        : text.paymentNeedsAccount,
                    actionLabel: (active.isNotEmpty)
                        ? (widget.subscriptions
                              ? text.subscriptionsAdd
                              : text.paymentAdd)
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
                    label: Text(
                      widget.subscriptions
                          ? text.subscriptionsAdd
                          : text.paymentAdd,
                    ),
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
                          if (!widget.subscriptions)
                            _categoryLabel(payment.category, text),
                          if (payment.subscription?.trialEnds case final trial?
                              when !payment.archived && !trial.isBefore(today))
                            '${payment.reminderDays != null && !today.isBefore(trial.subtract(Duration(days: payment.reminderDays!))) ? text.subscriptionsTrialReminder : text.subscriptionsTrialEnds} · ${DateFormat.yMMMd(locale).format(trial)}',
                          if (payment.requiredPayment) text.paymentRequired,
                          if (payment.cancelled)
                            text.paymentCancelled
                          else if (payment.archived)
                            text.financeArchived
                          else if (payment.paused)
                            text.paymentPaused
                          else if (payment.waitingForFunds)
                            text.paymentPendingFunds
                          else if (payment.due.isBefore(today))
                            text.paymentOverdue
                          else if (payment.shouldRemindOn(today))
                            text.paymentReminderReady,
                          if (completed[payment.id]?['show_completion'] ==
                                  true &&
                              !payment.waitingForFunds)
                            completed[payment.id]?['automatic'] == true
                                ? text.paymentAutoRecorded
                                : text.paymentRecorded,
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
                          if (!payment.archived)
                            PopupMenuButton<PaymentAction>(
                              enabled: !_busy,
                              onSelected: (action) => _resolve(
                                payment,
                                byId[payment.accountId]!['currency'] as String,
                                action,
                              ),
                              itemBuilder: (context) => [
                                if (!payment.paused &&
                                    byId[payment.accountId]!['archived'] !=
                                        true)
                                  PopupMenuItem(
                                    value: PaymentAction.confirm,
                                    child: Text(text.paymentConfirm),
                                  ),
                                if (!payment.paused) ...[
                                  PopupMenuItem(
                                    value: PaymentAction.postpone,
                                    child: Text(text.paymentPostpone),
                                  ),
                                  PopupMenuItem(
                                    value: PaymentAction.skip,
                                    child: Text(text.paymentSkip),
                                  ),
                                ],
                                PopupMenuItem(
                                  value: PaymentAction.cancel,
                                  child: Text(text.paymentCancel),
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
            if (widget.payment.subscription != null &&
                widget.title == text.paymentCancel)
              Text(
                text.subscriptionsAnnualSavings(
                  widget.hideAmounts
                      ? '•••• ${widget.currency}'
                      : formatExactMoney(
                          widget.payment.estimatedAnnualCost(),
                          widget.currency,
                          Localizations.localeOf(context).toLanguageTag(),
                        ),
                ),
              ),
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
    required this.subscription,
    required this.hideAmounts,
  });
  final LocalLedger ledger;
  final List<JournalEntry> accounts;
  final List<PaymentCategory> categories;
  final PlannedPayment? payment;
  final PlannedPayment? draft;
  final bool subscription;
  final bool hideAmounts;

  @override
  State<_PaymentEditor> createState() => _PaymentEditorState();
}

class _PaymentEditorState extends State<_PaymentEditor> {
  final _form = GlobalKey<FormState>();
  PlannedPayment? get _initial => widget.payment ?? widget.draft;
  late final _name = TextEditingController(text: _initial?.name);
  late final _management = TextEditingController(
    text: _initial?.subscription?.managementLink,
  );
  late String _service = _initial?.subscription?.service ?? '';
  late DateTime? _trialEnds = _initial?.subscription?.trialEnds;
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
  late bool _automatic = _initial?.automatic ?? false;
  late bool _variable = _initial?.variableAmount ?? false;
  late bool _notify = _initial?.notifyOnCompletion ?? false;
  late int _reminderDays = _initial?.reminderDays ?? -1;
  bool _saving = false;
  bool _failed = false;
  bool _limited = false;

  String get _currency =>
      widget.accounts.firstWhere((row) => row['id'] == _account)['currency']
          as String;

  @override
  void dispose() {
    _name.dispose();
    _management.dispose();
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

  Future<void> _pickTrialEnd() async {
    final initial = _trialEnds ?? _due;
    final result = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(initial.year > 2199 ? initial.year : 2199, 12, 31),
    );
    if (result != null && mounted) {
      setState(() {
        _trialEnds = calendarDay(result);
        if (_trialEnds!.isAfter(_due)) _due = _trialEnds!;
      });
    }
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
          automatic: _automatic && !_variable,
          variableAmount: _variable,
          notifyOnCompletion: _notify,
          reminderDays: _reminderDays < 0 ? null : _reminderDays,
          cancelled: _archived && previous?.cancelled == true,
          subscription: widget.subscription
              ? SubscriptionDetails(
                  service: _service.isEmpty ? null : _service,
                  trialEnds: _trialEnds,
                  managementLink: _management.text.trim().isEmpty
                      ? null
                      : _management.text.trim(),
                )
              : null,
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
          widget.subscription
              ? (widget.payment == null
                    ? text.subscriptionsAdd
                    : text.subscriptionsTitle)
              : (widget.payment == null
                    ? text.newPaymentTitle
                    : text.paymentEdit),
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
                if (widget.subscription)
                  DropdownButtonFormField<String>(
                    initialValue: _subscriptionServices.containsKey(_service)
                        ? _service
                        : '',
                    decoration: InputDecoration(
                      labelText: text.subscriptionsService,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(text.incomeCustom),
                      ),
                      for (final entry in _subscriptionServices.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            final oldName = _subscriptionServices[_service];
                            _service = value ?? '';
                            if (_name.text.trim().isEmpty ||
                                _name.text == oldName) {
                              _name.text =
                                  _subscriptionServices[_service] ?? '';
                            }
                          }),
                  ),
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
                if (!widget.subscription)
                  DropdownButtonFormField<PaymentCategory>(
                    isExpanded: true,
                    initialValue: _category,
                    decoration: InputDecoration(
                      labelText: text.paymentCategory,
                    ),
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
                    title: Text(
                      widget.subscription
                          ? text.subscriptionsRenewal
                          : text.paymentDue,
                    ),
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
                if (widget.subscription) ...[
                  Card(
                    child: ListTile(
                      title: Text(text.subscriptionsTrialEnds),
                      subtitle: _trialEnds == null
                          ? null
                          : Text(DateFormat.yMMMd(locale).format(_trialEnds!)),
                      onTap: _saving ? null : _pickTrialEnd,
                      trailing: _trialEnds == null
                          ? const Icon(Icons.event_outlined)
                          : IconButton(
                              tooltip: text.debtClearDue,
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => _trialEnds = null),
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                  ),
                  TextFormField(
                    controller: _management,
                    decoration: InputDecoration(
                      labelText: text.subscriptionsManagement,
                      suffixIcon: IconButton(
                        tooltip: text.subscriptionsCopyLink,
                        onPressed: () async {
                          final link = _management.text.trim();
                          if (SubscriptionDetails.validLink(link)) {
                            await Clipboard.setData(ClipboardData(text: link));
                          }
                        },
                        icon: const Icon(Icons.copy),
                      ),
                    ),
                    keyboardType: TextInputType.url,
                    validator: (value) {
                      final link = value?.trim() ?? '';
                      return link.isEmpty || SubscriptionDetails.validLink(link)
                          ? null
                          : text.authInvalid;
                    },
                  ),
                  if (_initial?.subscription?.prices case final prices?
                      when prices.isNotEmpty)
                    ExpansionTile(
                      title: Text(text.subscriptionsPriceHistory),
                      children: [
                        for (final price in prices.reversed)
                          ListTile(
                            title: Text(
                              DateFormat.yMMMd(locale)
                                  .format(price.from.toLocal()),
                            ),
                            trailing: Text(
                              widget.hideAmounts
                                  ? '•••• ${price.currency}'
                                  : formatMoney(
                                      price.amountMinor,
                                      price.currency,
                                      locale,
                                    ),
                            ),
                          ),
                      ],
                    ),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: DropdownButtonFormField<int>(
                      initialValue: _reminderDays,
                      decoration: InputDecoration(
                        labelText: text.paymentReminder,
                      ),
                      items: [
                        for (final days in {-1, 0, 1, 3, 7, _reminderDays})
                          DropdownMenuItem(
                            value: days,
                            child: Text(switch (days) {
                              -1 => text.paymentReminderOff,
                              0 => text.paymentReminderSameDay,
                              _ => text.paymentReminderBefore(days),
                            }),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _reminderDays = value!),
                    ),
                  ),
                ),
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(text.paymentVariable),
                  value: _variable,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          _variable = value ?? false;
                          if (_variable) _automatic = false;
                        }),
                ),
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(text.paymentRequired),
                  value: _required,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _required = value ?? false),
                ),
                if (widget.payment != null) ...[
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(text.paymentPaused),
                    value: _paused,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _paused = value ?? false),
                  ),
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(text.financeArchived),
                    value: _archived,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _archived = value ?? false),
                  ),
                ],
                if (_failed)
                  Text(_limited ? text.plusFreeLimit : text.financeSaveFailed),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(text.paymentAutomatic),
                        subtitle: !widget.ledger.canUsePlus
                            ? const Text('Snap Plus')
                            : null,
                        value: widget.ledger.canUsePlus && _automatic,
                        onChanged:
                            _saving || _variable || !widget.ledger.canUsePlus
                            ? null
                            : (value) =>
                                  setState(() => _automatic = value ?? false),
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
                      CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(text.paymentNotifyOnCompletion),
                        value: _notify,
                        onChanged: _saving
                            ? null
                            : (value) =>
                                  setState(() => _notify = value ?? false),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(
                    widget.payment == null
                        ? text.paymentAddButton
                        : text.financeSave,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
