import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'finance_page.dart';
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
            if (accounts.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(text.businessAccountsEmpty),
              ),
            for (final account in accounts)
              Card(
                child: ListTile(
                  title: Text(account['name'] as String),
                  subtitle: Text(
                    '${_AccountKind.values.firstWhere((kind) => kind.code == account['kind']).label(text)} · ${text.businessAccountOpening}',
                  ),
                  trailing: Text(
                    formatMoney(
                      account['opening_minor'] as int,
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
