import 'dart:async';
import 'dart:io';
import 'dart:math';

// CupertinoPicker provides the native-style wheel used for percentage selection.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'auth_page.dart';
import 'finance_categories.dart';
import 'goal_artwork.dart';
import 'goal_plan.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'money.dart';
import 'offline_journal.dart';

export 'money.dart';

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

Map<String, String> operationKinds(AppLocalizations text) => {
  'income': text.financeIncome,
  'expense': text.financeExpense,
  'transfer': text.financeTransfer,
  'exchange': text.financeExchange,
};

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
              if (_accounts.isEmpty)
                OutlinedButton(
                  onPressed: _offline || _busy
                      ? null
                      : () => _editor(account: true),
                  child: Text(text.financeAddAccount),
                ),
              if (_accounts.any((row) => row['archived'] != true))
                FilledButton(
                  onPressed: _busy ? null : _editor,
                  child: Text(text.quickAdd),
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
    this.initialSource,
    this.goal = false,
    this.allowNote = false,
    this.allowCategory = false,
    this.operationDraft,
    this.editOperation = false,
    required this.record,
  });

  final Future<void> Function(JournalEntry) createAccount;
  final Future<void> Function(String, JournalEntry) updateAccount;
  final String initialKind;
  final String? initialDestination;
  final String? initialSource;
  final bool goal;
  final bool allowNote;
  final bool allowCategory;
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

  @override
  void initState() {
    super.initState();
    _currency.addListener(_refreshGoalPlan);
    _amount.addListener(_refreshGoalPlan);
  }

  void _refreshGoalPlan() {
    if (widget.goal && mounted) setState(() {});
  }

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
  late bool _showMore =
      (widget.operationDraft?['name'] as String?)?.isNotEmpty == true ||
      (widget.operationDraft?['note'] as String?)?.isNotEmpty == true ||
      (widget.operationDraft?['memo'] as String?)?.isNotEmpty == true ||
      (widget.operationDraft?['tags'] as List?)?.isNotEmpty == true;

  String? get _baseCurrency => widget.accounts
      .where(
        (account) =>
            account['archived'] != true && account['goal_target_minor'] == null,
      )
      .map((account) => account['currency'] as String?)
      .whereType<String>()
      .firstOrNull;
  int? _fundingPercent;
  late String? _source =
      widget.operationDraft?['account_id'] as String? ??
      widget.initialSource ??
      _sources.firstOrNull?['id'] as String?;
  List<JournalEntry> get _sources {
    final destination = widget.initialDestination;
    if (destination != null) {
      return widget.accounts
          .where(
            (row) =>
                row['id'] != destination &&
                row['currency'] == _code(destination),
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
          if (widget.allowNote && _title.text.trim().isNotEmpty)
            'name': _title.text.trim(),
          if (widget.allowNote && _note.text.trim().isNotEmpty)
            'note': _note.text.trim(),
          if (widget.allowNote && tags.isNotEmpty) 'tags': tags.toList(),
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
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: DropdownButtonFormField<String>(
        isExpanded: true,
        key: ValueKey((
          label,
          selected,
          choices.map((row) => row['id']).join(),
        )),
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
      ),
    ),
  );

  int get _sourceBalance =>
      widget.accounts
          .where((account) => account['id'] == _source)
          .map((account) => account['balance_minor'] as int? ?? 0)
          .firstOrNull ??
      0;

  void _setFundingPercent(int percent) {
    final balance = _sourceBalance;
    if (balance <= 0) return;
    final selected =
        (BigInt.from(balance) * BigInt.from(percent) ~/ BigInt.from(100))
            .toInt();
    setState(() {
      _fundingPercent = percent;
      _amount.text = moneyInput(selected, _code(_source));
    });
  }

  Future<void> _chooseGoalCurrency() async {
    FocusManager.instance.primaryFocus?.unfocus();
    const currencies = [
      'USD',
      'EUR',
      'GBP',
      'JPY',
      'CNY',
      'CHF',
      'CAD',
      'AUD',
      'RUB',
      'BYN',
    ];
    final current = currencies.indexOf(_currency.text.trim().toUpperCase());
    var selected = current < 0 ? 0 : current;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                AppLocalizations.of(context)!.goalCurrencyChoose,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            SizedBox(
              height: 190,
              child: CupertinoPicker(
                scrollController: FixedExtentScrollController(
                  initialItem: selected,
                ),
                itemExtent: 42,
                onSelectedItemChanged: (index) => selected = index,
                children: [
                  for (final code in currencies) Center(child: Text(code)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: FilledButton(
                onPressed: () {
                  _currency.text = currencies[selected];
                  Navigator.pop(context);
                },
                child: Text(AppLocalizations.of(context)!.financeSave),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseFundingPercent() async {
    FocusManager.instance.primaryFocus?.unfocus();
    var selected = _fundingPercent ?? 25;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                AppLocalizations.of(context)!.goalAmountWheel,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            SizedBox(
              height: 190,
              child: CupertinoPicker(
                scrollController: FixedExtentScrollController(
                  initialItem: selected - 1,
                ),
                itemExtent: 42,
                onSelectedItemChanged: (index) => selected = index + 1,
                children: [
                  for (var index = 1; index <= 100; index++)
                    Center(child: Text('$index%')),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: FilledButton(
                onPressed: () {
                  _setFundingPercent(selected);
                  Navigator.pop(context);
                },
                child: Text(AppLocalizations.of(context)!.financeSave),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _goalIntro(AppLocalizations text) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(Icons.flag_outlined, size: 28),
            ),
            const SizedBox(height: 16),
            Text(
              text.goalEditorSubtitle,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text.goalEditorHint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fundingChooser(AppLocalizations text) {
    final theme = Theme.of(context);
    final balance = _sourceBalance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text.goalAvailableBalance, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              formatMoney(
                balance,
                _code(_source),
                Localizations.localeOf(context).toLanguageTag(),
              ),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.tune, size: 18),
                  label: Text(
                    _fundingPercent == null
                        ? text.goalAmountWheel
                        : '$_fundingPercent%',
                  ),
                  onPressed: _saving || balance <= 0
                      ? null
                      : _chooseFundingPercent,
                ),
                ActionChip(
                  label: Text(text.goalAllBalance),
                  onPressed: _saving || balance <= 0
                      ? null
                      : () => _setFundingPercent(100),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              text.goalTransferNote,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final title = widget.operationDraft != null
        ? (widget.editOperation ? text.historyEdit : text.historyRepeat)
        : widget.goal
        ? (widget.existing == null ? text.addGoal : text.editGoal)
        : widget.existing != null
        ? text.financeEdit
        : widget.account
        ? text.financeAddAccount
        : text.quickAdd;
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
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (widget.account) ...[
                  if (widget.goal) ...[
                    _goalIntro(text),
                    const SizedBox(height: 16),
                  ],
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
                        labelText: widget.goal
                            ? text.goalCurrencyCustom
                            : text.setupCurrencies,
                        suffixIcon: widget.goal
                            ? IconButton(
                                tooltip: text.goalCurrencyChoose,
                                onPressed: _saving ? null : _chooseGoalCurrency,
                                icon: const Icon(Icons.unfold_more),
                              )
                            : null,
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
                    if (widget.existing == null) ...[
                      const SizedBox(height: 8),
                      Text(
                        text.goalSuggestedTarget,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final preset in [1000, 5000, 10000, 50000])
                            ActionChip(
                              label: Text(
                                NumberFormat.decimalPattern().format(preset),
                              ),
                              onPressed: _saving
                                  ? null
                                  : () => setState(
                                      () => _target.text = preset.toString(),
                                    ),
                            ),
                        ],
                      ),
                    ],
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _target,
                      builder: (context, targetValue, _) {
                        final currency =
                            widget.existing?['currency'] as String? ??
                            _currency.text.trim().toUpperCase();
                        if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                          return const SizedBox.shrink();
                        }
                        final target = minorUnits(targetValue.text, currency);
                        if (target == null || target <= 0) {
                          return const SizedBox.shrink();
                        }
                        final saved =
                            widget.existing?['balance_minor'] as int? ??
                            minorUnits(_amount.text, currency) ??
                            0;
                        final plan = goalContribution(
                          saved,
                          target,
                          _goalDeadline,
                          DateTime.now(),
                        );
                        if (plan == null) return const SizedBox.shrink();
                        final locale = Localizations.localeOf(context)
                            .toLanguageTag();
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.auto_graph_outlined),
                            title: Text(
                              text.goalFundingPlan(
                                formatExactMoney(plan.daily, currency, locale),
                                formatExactMoney(
                                  plan.monthly,
                                  currency,
                                  locale,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Card(
                      child: ListTile(
                        title: Text(text.goalDeadline),
                        subtitle: _goalDeadline == null
                            ? null
                            : Text(
                                DateFormat.yMMMd(
                                  Localizations.localeOf(context)
                                      .toLanguageTag(),
                                ).format(_goalDeadline!),
                              ),
                        onTap: _saving ? null : _pickGoalDeadline,
                        trailing: _goalDeadline == null
                            ? const Icon(Icons.event_outlined)
                            : IconButton(
                                tooltip: text.debtClearDue,
                                onPressed: _saving
                                    ? null
                                    : () =>
                                          setState(() => _goalDeadline = null),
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
                  if (widget.initialDestination == null)
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final entry in operationKinds(text).entries)
                            if (entry.key == 'income' ||
                                entry.key == 'expense' ||
                                widget.accounts.any(
                                  (row) => widget.accounts.any(
                                    (other) =>
                                        other['id'] != row['id'] &&
                                        (row['currency'] ==
                                                other['currency']) ==
                                            (entry.key == 'transfer'),
                                  ),
                                ))
                              ChoiceChip(
                                selected: _kind == entry.key,
                                label: Text(entry.value),
                                onSelected: _saving
                                    ? null
                                    : (_) => setState(() {
                                        _kind = entry.key;
                                        _category = 'none';
                                        _destination = null;
                                        if (!_sources.any(
                                          (row) => row['id'] == _source,
                                        )) {
                                          _source =
                                              _sources.firstOrNull?['id']
                                                  as String?;
                                        }
                                      }),
                              ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _amount,
                    enabled: !_saving,
                    validator: (value) => requireAmount(value, _code(_source)),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.displaySmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                    onChanged: (_) {
                      if (_fundingPercent != null) {
                        setState(() => _fundingPercent = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: text.financeAmount,
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintText: '0.00',
                      hintStyle: Theme.of(context).textTheme.displaySmall
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                      suffixIcon:
                          _code(_source).isNotEmpty &&
                              _code(_source) != _baseCurrency
                          ? Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: 8,
                              ),
                              child: Text(
                                _code(_source),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            )
                          : null,
                      suffixIconConstraints: const BoxConstraints(),
                      border: InputBorder.none,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final increment in [100, 500, 1000])
                        ActionChip(
                          label: Text('+$increment'),
                          onPressed: _saving || _source == null
                              ? null
                              : () {
                                  final currency = _code(_source);
                                  final current = _amount.text.trim().isEmpty
                                      ? 0
                                      : minorUnits(_amount.text, currency);
                                  final addition = minorUnits(
                                    increment.toString(),
                                    currency,
                                  );
                                  if (current == null ||
                                      addition == null ||
                                      current < 0 ||
                                      current + addition > 1000000000000000) {
                                    return;
                                  }
                                  setState(() {
                                    _fundingPercent = null;
                                    _amount.text = moneyInput(
                                      current + addition,
                                      currency,
                                    );
                                  });
                                },
                        ),
                      if (_kind != 'income' &&
                          _sourceBalance > 0 &&
                          widget.initialDestination == null)
                        ActionChip(
                          label: Text(text.goalAllBalance),
                          onPressed: _saving
                              ? null
                              : () => _setFundingPercent(100),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _accountSelect(
                    label: text.authAccount,
                    selected: _source,
                    choices: _sources,
                    invalid: text.authInvalid,
                    onChanged: (value) => setState(() {
                      _source = value;
                      if (_fundingPercent != null) {
                        _fundingPercent = null;
                        _amount.clear();
                      }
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
                      onChanged: (value) =>
                          setState(() => _destination = value),
                    ),
                  if (widget.initialDestination != null && _source != null)
                    _fundingChooser(text),
                  if (_kind == 'exchange')
                    _money(
                      _received,
                      text.financeReceived,
                      (value) => requireAmount(value, _code(_destination)),
                    ),
                  if (widget.allowCategory && categoriesFor(_kind).isNotEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(_kind),
                          initialValue: _category,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: text.paymentCategory,
                          ),
                          items: [
                            for (final category in [
                              'none',
                              ...categoriesFor(_kind),
                            ])
                              DropdownMenuItem(
                                value: category,
                                child: Text(text.ledgerCategoryLabel(category)),
                              ),
                          ],
                          onChanged: _saving
                              ? null
                              : (value) => setState(() => _category = value!),
                        ),
                      ),
                    ),
                  if (widget.allowNote) ...[
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.calendar_today_outlined),
                        title: Text(text.operationDate),
                        subtitle: Text(
                          DateFormat.yMMMd(
                            Localizations.localeOf(context).toLanguageTag(),
                          ).format(_time),
                        ),
                        onTap: _saving ? null : _pickDate,
                      ),
                    ),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.tune),
                        title: Text(text.more),
                        trailing: Icon(
                          _showMore ? Icons.expand_less : Icons.expand_more,
                        ),
                        onTap: _saving
                            ? null
                            : () => setState(() => _showMore = !_showMore),
                      ),
                    ),
                    if (_showMore) ...[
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
                      TextFormField(
                        controller: _note,
                        enabled: !_saving,
                        maxLength: 160,
                        decoration: InputDecoration(
                          labelText: text.operationNote,
                        ),
                      ),
                    ],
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
      ),
    );
  }
}
