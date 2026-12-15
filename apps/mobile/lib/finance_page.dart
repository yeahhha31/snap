import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'auth_page.dart';
import 'finance_categories.dart';
import 'goal_artwork.dart';
import 'goal_plan.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';

String newLedgerId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

int? minorUnits(String input, String currency) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  final normalized = input.trim().replaceAll(',', '.');
  final match = RegExp(r'^(-?)([0-9]{1,15})(?:\.([0-9]+))?$')
      .firstMatch(normalized);
  if (match == null) return null;
  final fraction = match[3] ?? '';
  if (fraction.length > precision) return null;
  final digits = '${match[2]}${fraction.padRight(precision, '0')}';
  final value = int.tryParse('${match[1]}$digits');
  return value == null || value.abs() > 1000000000000000 ? null : value;
}

String moneyInput(int minor, String currency) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  if (precision == 0) return minor.toString();
  final digits = minor.toString().padLeft(precision + 1, '0');
  return '${digits.substring(0, digits.length - precision)}.${digits.substring(digits.length - precision)}';
}

String formatMoney(int minor, String currency, String locale) =>
    formatExactMoney(BigInt.from(minor), currency, locale);

String formatExactMoney(BigInt minor, String currency, String locale) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  final digits = minor.abs().toString().padLeft(precision + 1, '0');
  final format = NumberFormat.decimalPattern(locale);
  final integerDigits = digits.substring(0, digits.length - precision);
  final parsed = int.tryParse(integerDigits);
  final integer = parsed == null ? integerDigits : format.format(parsed);
  final decimals = precision == 0
      ? ''
      : '${format.symbols.DECIMAL_SEP}${digits.substring(digits.length - precision)}';
  return '${minor.isNegative ? '−' : ''}$integer$decimals $currency';
}

Map<String, String> operationKinds(AppLocalizations text) => {
  'income': text.financeIncome,
  'expense': text.financeExpense,
  'transfer': text.financeTransfer,
  'exchange': text.financeExchange,
};

class GoalBalanceSummary extends StatelessWidget {
  const GoalBalanceSummary({
    super.key,
    required this.goal,
    required this.hideAmounts,
  });

  final JournalEntry goal;
  final bool hideAmounts;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final currency = goal['currency'] as String;
    final balance = BigInt.from(goal['balance_minor'] as int);
    final remainder = BigInt.from(goal['goal_target_minor'] as int) - balance;
    String money(BigInt amount) => hideAmounts
        ? '•••• $currency'
        : formatExactMoney(amount, currency, locale);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(goal['name'] as String, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                for (final (label, amount) in [
                  (text.goalSaved, balance),
                  (
                    text.goalRemaining,
                    remainder.isNegative ? BigInt.zero : remainder,
                  ),
                ])
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(money(amount), style: theme.textTheme.titleSmall),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class FinancePage extends StatefulWidget {
  const FinancePage({super.key, required this.client, this.quickEntry = false});

  final AuthClient client;
  final bool quickEntry;

  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> {
  List<JournalEntry> _accounts = [];
  List<JournalEntry> _operations = [];
  int? _cursor;
  bool _busy = false;
  bool _needsLogin = false;
  bool _failed = false;
  bool _openedQuickEntry = false;
  bool _offline = false;
  bool _conflict = false;
  DateTime? _lastSync;
  List<JournalEntry> _pending = [];
  Timer? _retry;
  late final _journal = OfflineJournal.openOnDevice();

  @override
  void initState() {
    super.initState();
    _load();
    _retry = Timer.periodic(const Duration(seconds: 15), (_) {
      if ((_pending.isNotEmpty && !_conflict) || _offline) _load();
    });
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  bool _transient(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException ||
      error is HandshakeException ||
      (error is AuthFailure && (error.status >= 500 || error.status == 429));

  Future<({bool conflict, List<String> confirmed})> _flush(
    OfflineJournal journal,
    String scope,
  ) async {
    var conflict = false;
    final confirmed = <String>[];
    for (final entry in await journal.pending(scope)) {
      try {
        await widget.client.recordOperation(entry, owner: scope);
        confirmed.add(entry['client_id'] as String);
      } on AuthFailure catch (error) {
        if (![400, 403, 404, 409, 422].contains(error.status)) rethrow;
        conflict = true;
      }
    }
    return (conflict: conflict, confirmed: confirmed);
  }

  Future<void> _record(JournalEntry entry) async {
    final scope = await widget.client.rememberedOwner();
    if (scope == null) throw const AuthFailure(401);
    await (await _journal).enqueue(scope, entry);
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _needsLogin = false;
      _failed = false;
    });
    String? scope;
    OfflineJournal? journal;
    try {
      journal = await _journal;
      scope = await widget.client.rememberedOwner();
      final sync = !append && scope != null
          ? await _flush(journal, scope)
          : (conflict: _conflict, confirmed: <String>[]);
      final accounts = append ? _accounts : await widget.client.accounts();
      final page = await widget.client.operations(
        before: append ? _cursor : null,
      );
      final operations = [
        if (append) ..._operations,
        ...(page['items'] as List).cast<JournalEntry>(),
      ];
      final currentScope = await widget.client.rememberedOwner();
      if (scope != null && scope != currentScope) throw const AuthFailure(401);
      scope = currentScope;
      final now = DateTime.now();
      if (scope != null && !append) {
        await journal.cache(
          scope,
          LedgerSnapshot(
            accounts: accounts,
            operations: operations,
            syncedAt: now,
          ),
          acknowledged: sync.confirmed,
        );
      }
      final pending = scope == null
          ? <JournalEntry>[]
          : await journal.pending(scope);
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _operations = operations;
        _cursor = page['next_before'] as int?;
        _pending = pending;
        _offline = false;
        _conflict = sync.conflict;
        _lastSync = now;
      });
      _maybeQuickEntry();
    } on Exception catch (error) {
      if (!mounted) return;
      if (_transient(error) && journal != null && scope != null) {
        try {
          if (scope != await widget.client.rememberedOwner()) {
            throw const AuthFailure(401);
          }
          final cache = await journal.snapshot(scope);
          final pending = await journal.pending(scope);
          if (!mounted) return;
          setState(() {
            _accounts = cache?.accounts ?? [];
            _operations = cache?.operations ?? [];
            _pending = pending;
            _lastSync = cache?.syncedAt;
            _offline = true;
            _cursor = null;
          });
          _maybeQuickEntry();
        } on Exception {
          if (mounted) setState(() => _failed = true);
        }
      } else {
        setState(() {
          _needsLogin = error is AuthFailure && error.status == 401;
          _failed = !_needsLogin;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _maybeQuickEntry() {
    if (!widget.quickEntry ||
        _openedQuickEntry ||
        !_accounts.any((row) => row['archived'] != true)) {
      return;
    }
    _openedQuickEntry = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editor();
    });
  }

  Future<void> _editor({bool account = false, JournalEntry? existing}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FinanceEditor(
          createAccount: widget.client.createAccount,
          updateAccount: widget.client.updateAccount,
          accounts: _accounts.where((row) => row['archived'] != true).toList(),
          account: account,
          existing: existing,
          record: _record,
        ),
      ),
    );
    if (mounted && saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final kinds = operationKinds(text);
    final byId = {for (final row in _accounts) row['id']: row};
    return Scaffold(
      appBar: AppBar(title: Text(text.financeAccounts)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_needsLogin)
              FilledButton(
                onPressed: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AuthPage(client: widget.client),
                    ),
                  );
                  if (mounted) await _load();
                },
                child: Text(text.authLogin),
              )
            else if (_failed) ...[
              Text(text.authUnavailable),
              TextButton(onPressed: _load, child: Text(text.financeRefresh)),
            ] else if (!_busy || _accounts.isNotEmpty) ...[
              if (_offline) Text(text.syncOffline),
              if (_lastSync case final time?)
                Text(
                  '${text.syncLast}: ${DateFormat.yMd(locale).add_jm().format(time.toLocal())}',
                ),
              if (_pending.isNotEmpty)
                Text('${text.syncPending}: ${_pending.length}'),
              if (_conflict) Text(text.syncConflict),
              if (_offline || _pending.isNotEmpty)
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: Text(text.financeRefresh),
                ),
              for (final account in _accounts)
                ListTile(
                  title: Text(account['name'] as String),
                  trailing: account['archived'] == true
                      ? Text(text.financeArchived)
                      : null,
                  onTap: _offline || _busy
                      ? null
                      : () => _editor(account: true, existing: account),
                  subtitle: Text(
                    formatMoney(
                      account['balance_minor'] as int,
                      account['currency'] as String,
                      locale,
                    ),
                  ),
                ),
              OutlinedButton(
                onPressed: _offline || _busy
                    ? null
                    : () => _editor(account: true),
                child: Text(text.financeAddAccount),
              ),
              if (_accounts.any((row) => row['archived'] != true))
                FilledButton(
                  onPressed: _busy ? null : _editor,
                  child: Text(text.operationEntry),
                ),
              const SizedBox(height: 24),
              Text(
                text.historyTitle,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_operations.isEmpty && _pending.isEmpty)
                Text(text.historyDescription),
              for (final operation in _pending.reversed)
                ListTile(
                  title: Text(kinds[operation['kind']]!),
                  subtitle: Text(text.syncPending),
                  trailing: Text(
                    formatMoney(
                      operation['amount_minor'] as int,
                      byId[operation['account_id']]?['currency'] as String? ??
                          '',
                      locale,
                    ),
                  ),
                ),
              for (final operation in _operations)
                ListTile(
                  title: Text(kinds[operation['kind']]!),
                  subtitle: Text(
                    byId[operation['account_id']]?['name'] as String? ?? '',
                  ),
                  trailing: Text(
                    formatMoney(
                      operation['amount_minor'] as int,
                      byId[operation['account_id']]?['currency'] as String? ??
                          '',
                      locale,
                    ),
                  ),
                ),
              if (_cursor != null)
                TextButton(
                  onPressed: _busy ? null : () => _load(append: true),
                  child: Text(text.next),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class FinanceEditor extends StatefulWidget {
  const FinanceEditor({
    super.key,
    required this.createAccount,
    required this.updateAccount,
    required this.accounts,
    required this.account,
    this.existing,
    this.initialKind = 'expense',
    this.initialDestination,
    this.goal = false,
    this.allowNote = false,
    this.allowCategory = false,
    this.quickEntry = false,
    this.hideGoalAmounts = false,
    this.operationDraft,
    this.editOperation = false,
    required this.record,
  });

  final Future<void> Function(JournalEntry) createAccount;
  final Future<void> Function(String, JournalEntry) updateAccount;
  final String initialKind;
  final String? initialDestination;
  final bool goal;
  final bool allowNote;
  final bool allowCategory;
  final bool quickEntry;
  final bool hideGoalAmounts;
  final JournalEntry? operationDraft;
  final bool editOperation;
  final List<JournalEntry> accounts;
  final bool account;
  final JournalEntry? existing;
  final Future<void> Function(JournalEntry) record;

  @override
  State<FinanceEditor> createState() => _FinanceEditorState();
}

class _FinanceEditorState extends State<FinanceEditor> {
  final _form = GlobalKey<FormState>();
  final _idValue = newLedgerId();
  late DateTime _time = widget.editOperation
      ? DateTime.parse(widget.operationDraft!['occurred_at'] as String)
            .toLocal()
      : DateTime.now();

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _time,
      firstDate: DateTime(1900),
      lastDate: today,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _time = DateUtils.isSameDay(selected, today) ? today : selected;
    });
  }

  late final _name = TextEditingController(
    text: widget.existing?['name'] as String?,
  );
  late String _accountType =
      widget.existing?['account_type'] as String? ?? 'custom';
  late bool _archive = widget.existing?['archived'] as bool? ?? false;
  late bool _includeBalance =
      widget.existing?['include_in_balance'] as bool? ?? true;
  late bool _includeBudget =
      widget.existing?['include_in_budget'] as bool? ?? true;
  final _currency = TextEditingController();
  late final _amount = TextEditingController(
    text: _draftAmount('amount_minor', 'account_id'),
  );
  late final _received = TextEditingController(
    text: _draftAmount('destination_amount_minor', 'destination_id'),
  );
  late final _note = TextEditingController(
    text:
        (widget.operationDraft?['note'] ?? widget.operationDraft?['memo'])
            as String?,
  );
  late final _title = TextEditingController(
    text: widget.operationDraft?['name'] as String?,
  );
  late final _tags = TextEditingController(
    text: (widget.operationDraft?['tags'] as List?)?.whereType<String>().join(
      ', ',
    ),
  );

  String? _draftAmount(String field, String account) =>
      switch (widget.operationDraft?[field]) {
        final int value => moneyInput(
          value,
          _code(widget.operationDraft![account] as String?),
        ),
        _ => null,
      };

  late final _target = TextEditingController(
    text: switch (widget.existing?['goal_target_minor']) {
      final int target => moneyInput(
        target,
        widget.existing!['currency'] as String,
      ),
      _ => null,
    },
  );
  late GoalModel? _goalModel = GoalModel.fromId(widget.existing?['goal_model']);
  late GoalPriority _goalPriority = goalPriority(
    widget.existing?['goal_priority'],
  );
  late DateTime? _goalDeadline = goalDeadline(
    widget.existing?['goal_deadline'],
  );
  late bool _goalPaused = widget.existing?['goal_paused'] == true;
  late String _kind =
      widget.operationDraft?['kind'] as String? ?? widget.initialKind;
  late String _category =
      widget.operationDraft?['category'] as String? ?? 'none';
  bool _saving = false;
  bool _failed = false;
  bool _limited = false;
  late String? _source =
      widget.operationDraft?['account_id'] as String? ??
      _sources.firstOrNull?['id'] as String?;
  List<JournalEntry> get _sources {
    final destination = widget.initialDestination;
    if (destination != null) {
      return widget.accounts
          .where(
            (row) =>
                row['id'] != destination &&
                (row['currency'] == _code(destination)) ==
                    (_kind == 'transfer'),
          )
          .toList();
    }
    if (!_transfer) return widget.accounts;
    return widget.accounts
        .where(
          (row) => widget.accounts.any(
            (other) =>
                other['id'] != row['id'] &&
                (row['currency'] == other['currency']) == (_kind == 'transfer'),
          ),
        )
        .toList();
  }

  late String? _destination =
      widget.operationDraft?['destination_id'] as String? ??
      widget.initialDestination;

  JournalEntry? get _fundingGoal => widget.accounts
      .where(
        (row) =>
            row['id'] == widget.initialDestination &&
            row['goal_target_minor'] is int,
      )
      .firstOrNull;

  bool get _showTitleAndTags =>
      widget.allowNote && !widget.quickEntry && _fundingGoal == null;

  bool get _transfer => _kind == 'transfer' || _kind == 'exchange';
  String _code(String? identifier) =>
      widget.accounts
          .where((account) => account['id'] == identifier)
          .map((account) => account['currency'] as String)
          .firstOrNull ??
      '';

  @override
  void dispose() {
    for (final controller in [
      _name,
      _currency,
      _amount,
      _received,
      _target,
      _note,
      _title,
      _tags,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickGoalDeadline() async {
    final selected = _goalDeadline ?? DateTime.now();
    final result = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      initialDate: DateTime(selected.year, selected.month, selected.day),
      lastDate: DateTime(selected.year > 2199 ? selected.year : 2199, 12, 31),
    );
    if (result != null && mounted) {
      setState(
        () =>
            _goalDeadline = DateTime.utc(result.year, result.month, result.day),
      );
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failed = false;
      _limited = false;
    });
    try {
      if (widget.account) {
        final currency =
            widget.existing?['currency'] as String? ??
            _currency.text.trim().toUpperCase();
        final settings = <String, dynamic>{
          'name': _name.text.trim(),
          'account_type': widget.goal ? 'saving' : _accountType,
          'archived': _archive,
          'include_in_balance': _includeBalance,
          'include_in_budget': widget.goal ? false : _includeBudget,
          if (widget.goal) ...{
            'goal_target_minor': minorUnits(_target.text, currency),
            'goal_priority': _goalPriority.name,
            'goal_deadline': _goalDeadline?.toIso8601String(),
            'goal_paused': _goalPaused,
            if (_goalModel != null ||
                GoalModel.fromId(widget.existing?['goal_model']) != null)
              'goal_model': _goalModel?.id,
          },
        };
        if (widget.existing case final existing?) {
          await widget.updateAccount(existing['id'] as String, settings);
        } else {
          await widget.createAccount({
            ...settings,
            'id': _idValue,
            'currency': currency,
            'opening_minor': _amount.text.trim().isEmpty
                ? 0
                : minorUnits(_amount.text, currency),
          });
        }
      } else {
        final tags = _tags.text
            .split(',')
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toSet();
        await widget.record({
          'client_id': widget.editOperation
              ? widget.operationDraft!['client_id']
              : _idValue,
          'kind': _kind,
          'account_id': _source,
          'amount_minor': minorUnits(_amount.text, _code(_source)),
          'occurred_at': _time.toUtc().toIso8601String(),
          if (_showTitleAndTags && _title.text.trim().isNotEmpty)
            'name': _title.text.trim(),
          if (widget.allowNote && _note.text.trim().isNotEmpty)
            'note': _note.text.trim(),
          if (_showTitleAndTags && tags.isNotEmpty) 'tags': tags.toList(),
          if (widget.allowCategory && _category != 'none')
            'category': _category,
          if (_transfer) 'destination_id': _destination,
          if (_kind == 'exchange')
            'destination_amount_minor': minorUnits(
              _received.text,
              _code(_destination),
            ),
        });
      }
      if (mounted) Navigator.of(context).pop(true);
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

  Widget _money(
    TextEditingController controller,
    String label,
    String? Function(String?) validator,
  ) => TextFormField(
    controller: controller,
    enabled: !_saving,
    validator: validator,
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    decoration: InputDecoration(labelText: label),
  );

  Widget _accountSelect({
    required String label,
    required String? selected,
    required List<JournalEntry> choices,
    required ValueChanged<String?> onChanged,
    required String invalid,
  }) => DropdownButtonFormField<String>(
    key: ValueKey((label, selected, choices.map((row) => row['id']).join())),
    initialValue: selected,
    onChanged: _saving ? null : onChanged,
    validator: (value) => value == null ? invalid : null,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final account in choices)
        DropdownMenuItem(
          value: account['id'] as String,
          child: Text('${account['name']} · ${account['currency']}'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final fundingGoal = _fundingGoal;
    final title = widget.operationDraft != null
        ? (widget.editOperation ? text.historyEdit : text.historyRepeat)
        : widget.goal
        ? (widget.existing == null ? text.addGoal : text.editGoal)
        : widget.existing != null
        ? text.financeEdit
        : widget.account
        ? text.financeAddAccount
        : fundingGoal != null
        ? text.fundGoal
        : text.operationEntry;
    final types = {
      'custom': text.financeCustom,
      'cash': text.setupCash,
      'card': text.setupCard,
      'bank': text.setupBank,
      'saving': text.goalsTitle,
      'wallet': text.financeWallet,
    };
    String? requireAmount(String? value, String currency) {
      final amount = minorUnits(value ?? '', currency);
      return amount != null && amount > 0 ? null : text.authInvalid;
    }

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (widget.account) ...[
                TextFormField(
                  controller: _name,
                  enabled: !_saving,
                  maxLength: 100,
                  decoration: InputDecoration(labelText: text.setupName),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? text.authInvalid
                      : null,
                ),
                if (widget.existing == null) ...[
                  TextFormField(
                    controller: _currency,
                    enabled: !_saving,
                    maxLength: 3,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: text.setupCurrencies,
                    ),
                    validator: (value) =>
                        RegExp(r'^[A-Z]{3}$')
                            .hasMatch((value ?? '').trim().toUpperCase())
                        ? null
                        : text.authInvalid,
                  ),
                  _money(
                    _amount,
                    text.setupBalances,
                    (value) =>
                        (value ?? '').trim().isEmpty ||
                            minorUnits(
                                  value!,
                                  _currency.text.trim().toUpperCase(),
                                ) !=
                                null
                        ? null
                        : text.authInvalid,
                  ),
                ],
                if (widget.goal) ...[
                  _money(
                    _target,
                    text.goalTarget,
                    (value) => requireAmount(
                      value,
                      widget.existing?['currency'] as String? ??
                          _currency.text.trim().toUpperCase(),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      title: Text(text.goalDeadline),
                      subtitle: _goalDeadline == null
                          ? null
                          : Text(
                              DateFormat.yMMMd(
                                Localizations.localeOf(context).toLanguageTag(),
                              ).format(_goalDeadline!),
                            ),
                      onTap: _saving ? null : _pickGoalDeadline,
                      trailing: _goalDeadline == null
                          ? const Icon(Icons.event_outlined)
                          : IconButton(
                              tooltip: text.debtClearDue,
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => _goalDeadline = null),
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                  ),
                  DropdownButtonFormField<GoalPriority>(
                    initialValue: _goalPriority,
                    decoration: InputDecoration(labelText: text.goalPriority),
                    items: [
                      for (final priority in GoalPriority.values)
                        DropdownMenuItem(
                          value: priority,
                          child: Text(switch (priority) {
                            GoalPriority.high => text.goalPriorityHigh,
                            GoalPriority.normal => text.goalPriorityNormal,
                            GoalPriority.low => text.goalPriorityLow,
                          }),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _goalPriority = value!),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _goalModel?.id ?? '',
                    decoration: InputDecoration(
                      labelText: text.goalVisualModel,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(text.goalNoModel),
                      ),
                      for (final model in GoalModel.values)
                        DropdownMenuItem(
                          value: model.id,
                          child: Text(model.label(text)),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(
                            () => _goalModel = GoalModel.fromId(value),
                          ),
                  ),
                  if (_goalModel case final model?)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: GoalArtwork(model: model, progress: 1),
                    ),
                  if (widget.existing != null)
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(text.goalPaused),
                      value: _goalPaused,
                      onChanged: _saving
                          ? null
                          : (value) =>
                                setState(() => _goalPaused = value ?? false),
                    ),
                ],
                if (!widget.goal)
                  DropdownButtonFormField<String>(
                    initialValue: _accountType,
                    decoration: InputDecoration(
                      labelText: text.financeAccountType,
                    ),
                    items: [
                      for (final entry in types.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _accountType = value!),
                  ),
                SwitchListTile(
                  title: Text(text.financeForBalance),
                  value: _includeBalance,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _includeBalance = value),
                ),
                if (!widget.goal)
                  SwitchListTile(
                    title: Text(text.financeForBudget),
                    value: _includeBudget,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _includeBudget = value),
                  ),
                if (widget.existing != null)
                  SwitchListTile(
                    title: Text(text.financeArchived),
                    value: _archive,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _archive = value),
                  ),
              ] else ...[
                if (fundingGoal != null) ...[
                  GoalBalanceSummary(
                    goal: fundingGoal,
                    hideAmounts: widget.hideGoalAmounts,
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.initialDestination == null)
                  DropdownButtonFormField<String>(
                    initialValue: _kind,
                    items: [
                      for (final entry in operationKinds(text).entries)
                        if (entry.key == 'income' ||
                            entry.key == 'expense' ||
                            widget.accounts.any(
                              (row) => widget.accounts.any(
                                (other) =>
                                    other['id'] != row['id'] &&
                                    (row['currency'] == other['currency']) ==
                                        (entry.key == 'transfer'),
                              ),
                            ))
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() {
                            _kind = value!;
                            _category = 'none';
                            _destination = null;
                            if (!_sources.any((row) => row['id'] == _source)) {
                              _source = _sources.firstOrNull?['id'] as String?;
                            }
                          }),
                  ),
                _accountSelect(
                  label: text.authAccount,
                  selected: _source,
                  choices: _sources,
                  invalid: text.authInvalid,
                  onChanged: (value) => setState(() {
                    _source = value;
                    _destination = widget.initialDestination;
                  }),
                ),
                if (_transfer && widget.initialDestination == null)
                  _accountSelect(
                    label: text.financeDestination,
                    selected: _destination,
                    invalid: text.authInvalid,
                    choices: widget.accounts
                        .where(
                          (account) =>
                              account['id'] != _source &&
                              (account['currency'] == _code(_source)) ==
                                  (_kind == 'transfer'),
                        )
                        .toList(),
                    onChanged: (value) => setState(() => _destination = value),
                  ),
                _money(
                  _amount,
                  fundingGoal == null
                      ? text.financeAmount
                      : _kind == 'exchange'
                      ? '${text.goalFundingDebit} · ${_code(_source)}'
                      : '${text.goalFundingCredit} · ${_code(_destination)}',
                  (value) => requireAmount(value, _code(_source)),
                ),
                if (_kind == 'exchange')
                  _money(
                    _received,
                    fundingGoal == null
                        ? text.financeReceived
                        : '${text.goalFundingCredit} · ${_code(_destination)}',
                    (value) => requireAmount(value, _code(_destination)),
                  ),
                if (widget.allowCategory && categoriesFor(_kind).isNotEmpty)
                  DropdownButtonFormField<String>(
                    key: ValueKey(_kind),
                    initialValue: _category,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: text.paymentCategory,
                    ),
                    items: [
                      for (final category in ['none', ...categoriesFor(_kind)])
                        DropdownMenuItem(
                          value: category,
                          child: Text(text.ledgerCategoryLabel(category)),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _category = value!),
                  ),
                if (widget.allowNote) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_today_outlined),
                    title: Text(text.operationDate),
                    subtitle: Text(
                      DateFormat.yMMMd(
                        Localizations.localeOf(context).toLanguageTag(),
                      ).format(_time),
                    ),
                    onTap: _saving ? null : _pickDate,
                  ),
                  if (_showTitleAndTags) ...[
                    TextFormField(
                      controller: _title,
                      enabled: !_saving,
                      maxLength: 100,
                      decoration: InputDecoration(
                        labelText: text.operationTitle,
                      ),
                    ),
                    TextFormField(
                      controller: _tags,
                      enabled: !_saving,
                      maxLength: 160,
                      decoration: InputDecoration(
                        labelText: text.operationTagsInput,
                      ),
                    ),
                  ],
                  TextFormField(
                    controller: _note,
                    enabled: !_saving,
                    maxLength: 160,
                    decoration: InputDecoration(labelText: text.operationNote),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              if (_failed)
                Text(_limited ? text.plusFreeLimit : text.financeSaveFailed),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(
                  widget.operationDraft != null && !widget.editOperation
                      ? text.historyRepeat
                      : text.financeSave,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
