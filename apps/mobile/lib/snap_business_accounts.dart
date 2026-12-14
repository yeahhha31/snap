import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'business_expense_category.dart';
import 'snap_business_reserves.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_payouts.dart';

enum _AccountKind {
  bank,
  card,
  cash,
  foreignCurrency,
  advertising,
  reserve;

  String get code => this == foreignCurrency ? 'foreign_currency' : name;

  String label(AppLocalizations text) => switch (this) {
    bank => text.businessAccountBank,
    card => text.businessAccountCard,
    cash => text.businessAccountCash,
    foreignCurrency => text.businessAccountForeign,
    advertising => text.businessAccountAdvertising,
    reserve => text.businessAccountReserve,
  };
}

class SnapBusinessAccounts extends StatefulWidget {
  const SnapBusinessAccounts({
    super.key,
    required this.request,
    required this.onAccessExpired,
  });

  final BusinessRequest request;
  final VoidCallback onAccessExpired;

  @override
  State<SnapBusinessAccounts> createState() => _SnapBusinessAccountsState();
}

class _SnapBusinessAccountsState extends State<SnapBusinessAccounts> {
  List<Map<String, dynamic>>? _accounts;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final result = await widget.request('business/accounts');
      _accounts = (result['items'] as List).cast<Map<String, dynamic>>();
    } on AuthFailure catch (error) {
      _accounts = null;
      if (mounted && (error.status == 401 || error.status == 403)) {
        Navigator.pop(context);
        widget.onAccessExpired();
      }
    } on Exception {
      _accounts = null;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final outcome = await showDialog<Object>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _NewBusinessAccount(request: widget.request),
    );
    if (!mounted) return;
    if (outcome == false) {
      Navigator.pop(context);
      widget.onAccessExpired();
    } else if (outcome is Map<String, dynamic>) {
      setState(() => _accounts = [...?_accounts, outcome]);
    }
  }

  Future<void> _transfer(List<Map<String, dynamic>> accounts) async {
    final outcome = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _BusinessTransfer(accounts: accounts, request: widget.request),
    );
    if (!mounted || outcome == null) return;
    if (outcome) {
      await _load();
    } else {
      Navigator.pop(context);
      widget.onAccessExpired();
    }
  }

  Future<void> _reserves(Map<String, dynamic> account) async {
    final expired = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          BusinessReservesDialog(account: account, request: widget.request),
    );
    if (!mounted) return;
    if (expired == true) {
      Navigator.pop(context);
      widget.onAccessExpired();
    } else {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final accounts = _accounts;
    return Scaffold(
      appBar: AppBar(title: Text(text.businessAccounts)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading)
            const LinearProgressIndicator()
          else if (accounts == null)
            OutlinedButton(onPressed: _load, child: Text(text.financeRefresh))
          else ...[
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: Text(text.financeAddAccount),
            ),
            if (accounts.length >= 2)
              OutlinedButton.icon(
                onPressed: () => _transfer(accounts),
                icon: const Icon(Icons.swap_horiz),
                label: Text(text.financeTransfer),
              ),
            if (accounts.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(text.businessAccountsEmpty),
              ),
            for (final account in accounts)
              Card(
                child: ListTile(
                  title: Text(account['name'] as String),
                  onTap: () => _reserves(account),
                  subtitle: Text(
                    [
                      '${_AccountKind.values.firstWhere((kind) => kind.code == account['kind']).label(text)} · ${text.businessAccountBalance}',
                      if (account['reserved_minor'] case final String reserved
                          when reserved != '0') ...[
                        '${text.businessReserved} · ${formatExactMoney(BigInt.parse(reserved), account['currency'] as String, locale)}',
                        '${text.businessAvailable} · ${formatExactMoney(BigInt.parse(account['available_minor'] as String), account['currency'] as String, locale)}',
                      ],
                    ].join('\n'),
                  ),
                  trailing: Text(
                    formatExactMoney(
                      BigInt.parse(
                        (account['balance_minor'] ?? account['opening_minor'])
                            .toString(),
                      ),
                      account['currency'] as String,
                      locale,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _NewBusinessAccount extends StatefulWidget {
  const _NewBusinessAccount({required this.request});

  final BusinessRequest request;

  @override
  State<_NewBusinessAccount> createState() => _NewBusinessAccountState();
}

class _NewBusinessAccountState extends State<_NewBusinessAccount> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _currency = TextEditingController();
  final _opening = TextEditingController(text: '0');
  String _id = newLedgerId();
  _AccountKind _kind = _AccountKind.bank;
  bool _saving = false;
  bool _failed = false;
  Map<String, dynamic>? _lastPayload;

  String get _currencyCode => _currency.text.trim().toUpperCase();

  @override
  void dispose() {
    _name.dispose();
    _currency.dispose();
    _opening.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final details = <String, dynamic>{
      'name': _name.text.trim(),
      'kind': _kind.code,
      'currency': _currencyCode,
      'opening_minor': minorUnits(_opening.text, _currencyCode),
    };
    if (_lastPayload case final previous?) {
      if (details.entries.any((item) => item.value != previous[item.key])) {
        _id = newLedgerId();
      }
    }
    _lastPayload = details;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final saved = await widget.request(
        'business/accounts',
        payload: {'id': _id, ...details},
      );
      if (mounted) Navigator.pop(context, saved);
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, false);
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(text.financeAddAccount),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              enabled: !_saving,
              maxLength: 80,
              decoration: InputDecoration(labelText: text.businessAccountName),
              validator: (value) =>
                  value!.trim().isEmpty ? text.authInvalid : null,
            ),
            DropdownButtonFormField<_AccountKind>(
              initialValue: _kind,
              isExpanded: true,
              decoration: InputDecoration(labelText: text.financeAccountType),
              items: [
                for (final kind in _AccountKind.values)
                  DropdownMenuItem(value: kind, child: Text(kind.label(text))),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _kind = value!),
            ),
            TextFormField(
              controller: _currency,
              enabled: !_saving,
              maxLength: 3,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: text.businessCurrency),
              validator: (_) => RegExp(r'^[A-Z]{3}$').hasMatch(_currencyCode)
                  ? null
                  : text.authInvalid,
            ),
            TextFormField(
              controller: _opening,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(
                labelText: text.businessAccountOpening,
              ),
              validator: (_) => minorUnits(_opening.text, _currencyCode) == null
                  ? text.authInvalid
                  : null,
            ),
            if (_failed) Text(text.financeSaveFailed),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(text.financeSave),
        ),
      ],
    );
  }
}

class _BusinessTransfer extends StatefulWidget {
  const _BusinessTransfer({required this.accounts, required this.request});

  final List<Map<String, dynamic>> accounts;
  final BusinessRequest request;

  @override
  State<_BusinessTransfer> createState() => _BusinessTransferState();
}

class _BusinessTransferState extends State<_BusinessTransfer> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _received = TextEditingController();
  final _carrying = TextEditingController();
  final _fee = TextEditingController();
  late String _source = widget.accounts.first['id'] as String;
  late String _destination = widget.accounts[1]['id'] as String;
  String _id = newLedgerId();
  bool _saving = false;
  bool _failed = false;
  Map<String, Object?>? _last;

  Map<String, dynamic> _account(String id) =>
      widget.accounts.firstWhere((account) => account['id'] == id);

  String _currency(String id) => _account(id)['currency'] as String;

  int? get _feeMinor =>
      _fee.text.trim().isEmpty ? 0 : minorUnits(_fee.text, _currency(_source));

  bool get _exchange => _currency(_source) != _currency(_destination);

  @override
  void dispose() {
    _amount.dispose();
    _received.dispose();
    _carrying.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final amount = minorUnits(_amount.text, _currency(_source))!;
    final fee = _feeMinor!;
    final details = <String, Object?>{
      'source_id': _source,
      'destination_id': _destination,
      'amount_minor': amount,
      'fee_minor': fee,
      'carrying_minor': _exchange
          ? minorUnits(_carrying.text, _currency(_destination))
          : null,
      'received_minor': _exchange
          ? minorUnits(_received.text, _currency(_destination))!
          : amount,
    };
    if (_last case final previous?) {
      if (details.entries.any((item) => item.value != previous[item.key])) {
        _id = newLedgerId();
      }
    }
    _last = details;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.request(
        'business/accounts/transfers',
        payload: {'id': _id, ...details},
      );
      if (mounted) Navigator.pop(context, true);
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, false);
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final source = _account(_source);
    final available = BigInt.parse(
      (source['available_minor'] ??
              source['balance_minor'] ??
              source['opening_minor'])
          .toString(),
    );
    String? validateAmount(
      String? value,
      String currency, {
      bool checkBalance = false,
    }) {
      final amount = minorUnits(value ?? '', currency);
      if (amount == null || amount <= 0) return text.authInvalid;
      if (checkBalance && BigInt.from(amount + (_feeMinor ?? 0)) > available) {
        return text.businessTransferInsufficient;
      }
      return null;
    }

    DropdownButtonFormField<String> accountField(
      String label,
      String initial,
      ValueChanged<String> onChanged, {
      FormFieldValidator<String>? validator,
    }) => DropdownButtonFormField<String>(
      initialValue: initial,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide.none,
        ),
      ),
      items: [
        for (final account in widget.accounts)
          DropdownMenuItem(
            value: account['id'] as String,
            child: Text(
              '${account['name']} · ${account['currency']}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      validator: validator,
      onChanged: _saving ? null : (value) => setState(() => onChanged(value!)),
    );

    return AlertDialog(
      scrollable: true,
      title: Text(text.financeTransfer),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            accountField(text.businessTransferSource, _source, (id) {
              if (_currency(id) != _currency(_source)) {
                _amount.clear();
                _fee.clear();
                _carrying.clear();
              }
              _source = id;
            }),
            accountField(text.financeDestination, _destination, (id) {
              if (_currency(id) != _currency(_destination)) {
                _received.clear();
                _carrying.clear();
              }
              _destination = id;
            }, validator: (id) => id == _source ? text.authInvalid : null),
            TextFormField(
              controller: _amount,
              enabled: !_saving,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '${text.financeAmount} · ${_currency(_source)}',
                helperText:
                    '${text.businessAvailable}: ${formatExactMoney(available, _currency(_source), locale)}',
              ),
              validator: (value) =>
                  validateAmount(value, _currency(_source), checkBalance: true),
            ),
            if (_exchange)
              TextFormField(
                controller: _received,
                enabled: !_saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText:
                      '${text.financeReceived} · ${_currency(_destination)}',
                ),
                validator: (value) =>
                    validateAmount(value, _currency(_destination)),
              ),
            if (_exchange)
              TextFormField(
                controller: _carrying,
                enabled: !_saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText:
                      '${text.businessFxCarrying} · ${_currency(_destination)}',
                  helperText: text.businessFxCarryingHelp,
                  helperMaxLines: 3,
                ),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? null
                    : validateAmount(value, _currency(_destination)),
              ),
            TextFormField(
              controller: _fee,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText:
                    '${businessCategoryLabel(text, 'bank_fees', null)} · ${_currency(_source)}',
              ),
              validator: (_) => (_feeMinor ?? -1) < 0 ? text.authInvalid : null,
            ),
            if (_failed) Text(text.financeSaveFailed),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(text.financeSave),
        ),
      ],
    );
  }
}
