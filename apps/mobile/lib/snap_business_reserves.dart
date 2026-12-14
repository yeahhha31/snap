import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'finance_page.dart'
    hide minorUnits, moneyInput, formatMoney, formatExactMoney;
import 'money.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_payouts.dart';

class BusinessReservesDialog extends StatefulWidget {
  const BusinessReservesDialog({
    super.key,
    required this.account,
    required this.request,
  });

  final Map<String, dynamic> account;
  final BusinessRequest request;

  @override
  State<BusinessReservesDialog> createState() => _BusinessReservesDialogState();
}

class _BusinessReservesDialogState extends State<BusinessReservesDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _amount = TextEditingController();
  List<Map<String, dynamic>>? _reserves;
  ({String name, int amount, String id})? _pending;
  bool _busy = false;
  bool _failed = false;

  String get _path => "business/accounts/${widget.account['id']}/reserves";
  String get _currency => widget.account['currency'] as String;

  @override
  void initState() {
    super.initState();
    _perform(_load);
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final result = await widget.request(_path);
    _reserves = (result['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, true);
        return;
      }
      _failed = true;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    if (!_form.currentState!.validate()) return;
    final name = _name.text.trim();
    final amount = minorUnits(_amount.text, _currency)!;
    final prior = _pending;
    final id = prior?.name == name && prior?.amount == amount
        ? prior!.id
        : newLedgerId();
    _pending = (name: name, amount: amount, id: id);
    await _perform(() async {
      final result = await widget.request(
        '$_path/$id',
        method: 'PUT',
        payload: {'id': id, 'name': name, 'amount_minor': amount},
      );
      if (!mounted) return;
      _reserves = [..._reserves!, result];
      _pending = null;
      _name.clear();
      _amount.clear();
    });
  }

  Future<void> _release(String id) => _perform(() async {
    await widget.request('$_path/$id', method: 'DELETE');
    _reserves = _reserves!.where((row) => row['id'] != id).toList();
  });

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final reserves = _reserves;
    return AlertDialog(
      scrollable: true,
      title: Text("${text.businessReserves} · ${widget.account['name']}"),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (reserves != null) ...[
                if (reserves.isEmpty) Text(text.businessReserveEmpty),
                for (final row in reserves)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row['name'] as String),
                    subtitle: Text(
                      formatMoney(
                        row['amount_minor'] as int,
                        _currency,
                        locale,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: text.businessReleaseReserve,
                      onPressed: _busy
                          ? null
                          : () => _release(row['id'] as String),
                      icon: const Icon(Icons.lock_open_outlined),
                    ),
                  ),
                TextFormField(
                  controller: _name,
                  maxLength: 80,
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: text.businessReserveName,
                  ),
                  validator: (value) =>
                      value!.trim().isEmpty ? text.authInvalid : null,
                ),
                TextFormField(
                  controller: _amount,
                  enabled: !_busy,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: '${text.financeAmount} · $_currency',
                  ),
                  validator: (value) =>
                      (minorUnits(value ?? '', _currency) ?? 0) <= 0
                      ? text.authInvalid
                      : null,
                ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_failed) Text(text.financeSaveFailed),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(text.close),
        ),
        if (reserves == null && !_busy)
          TextButton(
            onPressed: () => _perform(_load),
            child: Text(text.financeRefresh),
          ),
        if (reserves != null)
          FilledButton(
            onPressed: _busy ? null : _add,
            child: Text(text.businessReserveAdd),
          ),
      ],
    );
  }
}
