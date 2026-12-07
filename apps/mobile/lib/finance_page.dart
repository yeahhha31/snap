import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'auth_page.dart';
import 'l10n/app_localizations.dart';
import 'offline_journal.dart';

typedef _Entry = Map<String, dynamic>;

String _id() {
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

String _format(int minor, String currency, String locale) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  final digits = minor.abs().toString().padLeft(precision + 1, '0');
  final format = NumberFormat.decimalPattern(locale);
  final integer = format.format(
    int.parse(digits.substring(0, digits.length - precision)),
  );
  final decimals = precision == 0
      ? ''
      : '${format.symbols.DECIMAL_SEP}${digits.substring(digits.length - precision)}';
  return '${minor < 0 ? '−' : ''}$integer$decimals $currency';
}

Map<String, String> _kinds(AppLocalizations text) => {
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
  List<_Entry> _accounts = [];
  List<_Entry> _operations = [];
  int? _cursor;
  bool _busy = false;
  bool _needsLogin = false;
  bool _failed = false;
  bool _openedQuickEntry = false;
  bool _offline = false;
  bool _conflict = false;
  DateTime? _lastSync;
  List<_Entry> _pending = [];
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

  Future<void> _record(_Entry entry) async {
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
        ...(page['items'] as List).cast<_Entry>(),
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
      final pending = scope == null ? <_Entry>[] : await journal.pending(scope);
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

  Future<void> _editor({bool account = false, _Entry? existing}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _FinanceEditor(
          client: widget.client,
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
    final kinds = _kinds(text);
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
                    _format(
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
                    _format(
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
                    _format(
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

class _FinanceEditor extends StatefulWidget {
  const _FinanceEditor({
    required this.client,
    required this.accounts,
    required this.account,
    this.existing,
    required this.record,
  });

  final AuthClient client;
  final List<_Entry> accounts;
  final bool account;
  final _Entry? existing;
  final Future<void> Function(_Entry) record;

  @override
  State<_FinanceEditor> createState() => _FinanceEditorState();
}

class _FinanceEditorState extends State<_FinanceEditor> {
  final _form = GlobalKey<FormState>();
  final _idValue = _id();
  final _time = DateTime.now().toUtc().toIso8601String();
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
  final _amount = TextEditingController();
  final _received = TextEditingController();
  String _kind = 'expense';
  bool _saving = false;
  bool _failed = false;
  late String? _source = widget.accounts.isEmpty
      ? null
      : widget.accounts.first['id'] as String;
  String? _destination;

  bool get _transfer => _kind == 'transfer' || _kind == 'exchange';
  String _code(String? identifier) =>
      widget.accounts
          .where((account) => account['id'] == identifier)
          .map((account) => account['currency'] as String)
          .firstOrNull ??
      '';

  @override
  void dispose() {
    for (final controller in [_name, _currency, _amount, _received]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      if (widget.account) {
        final settings = <String, dynamic>{
          'name': _name.text.trim(),
          'account_type': _accountType,
          'archived': _archive,
          'include_in_balance': _includeBalance,
          'include_in_budget': _includeBudget,
        };
        if (widget.existing case final existing?) {
          await widget.client.updateAccount(existing['id'] as String, settings);
        } else {
          final currency = _currency.text.trim().toUpperCase();
          await widget.client.createAccount({
            ...settings,
            'id': _idValue,
            'currency': currency,
            'opening_minor': _amount.text.trim().isEmpty
                ? 0
                : minorUnits(_amount.text, currency),
          });
        }
      } else {
        await widget.record({
          'client_id': _idValue,
          'kind': _kind,
          'account_id': _source,
          'amount_minor': minorUnits(_amount.text, _code(_source)),
          'occurred_at': _time,
          if (_transfer) 'destination_id': _destination,
          if (_kind == 'exchange')
            'destination_amount_minor': minorUnits(
              _received.text,
              _code(_destination),
            ),
        });
      }
      if (mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (mounted) setState(() => _failed = true);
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
    required List<_Entry> choices,
    required ValueChanged<String?> onChanged,
    required String invalid,
  }) => DropdownButtonFormField<String>(
    key: ValueKey(label),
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
    final title = widget.existing != null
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
                DropdownButtonFormField<String>(
                  initialValue: _kind,
                  items: [
                    for (final entry in _kinds(text).entries)
                      if (widget.accounts.length > 1 ||
                          entry.key == 'income' ||
                          entry.key == 'expense')
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          _kind = value!;
                          _destination = null;
                        }),
                ),
                _accountSelect(
                  label: text.authAccount,
                  selected: _source,
                  choices: widget.accounts,
                  invalid: text.authInvalid,
                  onChanged: (value) => setState(() {
                    _source = value;
                    _destination = null;
                  }),
                ),
                if (_transfer)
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
                  text.financeAmount,
                  (value) => requireAmount(value, _code(_source)),
                ),
                if (_kind == 'exchange')
                  _money(
                    _received,
                    text.financeReceived,
                    (value) => requireAmount(value, _code(_destination)),
                  ),
              ],
              const SizedBox(height: 16),
              if (_failed) Text(text.financeSaveFailed),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(text.financeSave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
