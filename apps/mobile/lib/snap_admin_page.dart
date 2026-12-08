import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'membership.dart';

class SnapAdminPage extends StatefulWidget {
  const SnapAdminPage({super.key, required this.access});

  final MembershipAccess access;

  @override
  State<SnapAdminPage> createState() => _SnapAdminPageState();
}

class _SnapAdminPageState extends State<SnapAdminPage> {
  late final _account = widget.access.account;
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  final _email = TextEditingController();
  final _historyEvery = TextEditingController();
  final _minutes = TextEditingController();
  final _countries = TextEditingController();
  final _minBuild = TextEditingController();
  final _maxBuild = TextEditingController();
  final _adsForm = GlobalKey<FormState>();
  String? _token;
  DateTime? _expires;
  Map<String, dynamic>? _ads;
  Map<String, dynamic>? _subject;
  bool _busy = false;
  String? _message;

  bool get _confirmed =>
      _token != null &&
      _account == widget.access.account &&
      (_expires?.isAfter(DateTime.now()) ?? false);

  @override
  void dispose() {
    for (final controller in [
      _code,
      _email,
      _historyEvery,
      _minutes,
      _countries,
      _minBuild,
      _maxBuild,
    ]) {
      controller.dispose();
    }
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    final text = AppLocalizations.of(context)!;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        _token = null;
        _ads = null;
        _subject = null;
      }
      _message = switch (error.status) {
        401 || 403 => text.adminConfirmationRequired,
        404 => text.adminNotFound,
        409 => text.adSettingsChanged,
        _ => text.financeSaveFailed,
      };
    } catch (_) {
      if (mounted) _message = text.financeSaveFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String? method,
    Map<String, dynamic>? payload,
  }) {
    if (!_confirmed) throw const AuthFailure(403);
    return widget.access.auth.ownerRequest(
      path,
      owner: _account!,
      adminToken: _token!,
      method: method,
      payload: payload,
    );
  }

  Future<void> _loadAds() async {
    final settings = await _request('ads');
    if (!mounted) return;
    _ads = settings;
    _historyEvery.text = "${settings['history_every']}";
    _minutes.text = "${settings['minimum_interval_minutes']}";
    _countries.text = (settings['countries'] as List? ?? []).join(', ');
    _minBuild.text = settings['min_build']?.toString() ?? '';
    _maxBuild.text = settings['max_build']?.toString() ?? '';
  }

  Future<void> _confirmOwner() => _perform(() async {
    final account = _account;
    if (account == null) throw const AuthFailure(403);
    final token = await widget.access.auth.confirmOwner(
      _code.text.trim(),
      owner: account,
    );
    if (!mounted) return;
    _code.clear();
    _token = token['token'] as String;
    _expires = DateTime.parse(token['expires_at'] as String);
    await _loadAds();
  });

  Future<void> _search(String email) async {
    final result = await _request(
      'find-user',
      payload: {'email': email.trim()},
    );
    if (mounted) _subject = result;
  }

  Future<void> _saveAds() => _perform(() async {
    if (_ads == null || !_adsForm.currentState!.validate()) return;
    final text = AppLocalizations.of(context)!;
    final saved = await _request(
      'ads',
      method: 'PUT',
      payload: {
        ..._ads!,
        'history_every': int.parse(_historyEvery.text.trim()),
        'minimum_interval_minutes': int.parse(_minutes.text.trim()),
        'countries': _countryCodes.toList(),
        'min_build': int.tryParse(_minBuild.text.trim()),
        'max_build': int.tryParse(_maxBuild.text.trim()),
      },
    );
    if (mounted) {
      _ads = saved;
      _message = text.adminSaved;
    }
  });

  Future<void> _editGift(
    Map<String, dynamic> subject, {
    Map<String, dynamic>? gift,
  }) async {
    final text = AppLocalizations.of(context)!;
    final email = subject['email'] as String;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _GiftPage(
          email: email,
          target: subject['id'] as String,
          gift: gift,
          save: (payload) => _request(
            gift == null ? 'gifts' : "gifts/${gift['id']}",
            method: gift == null ? 'POST' : 'PUT',
            payload: payload,
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (_confirmed) {
      await _perform(() => _search(email));
    } else {
      setState(() => _message = text.adminConfirmationRequired);
    }
  }

  Future<void> _revoke(Map<String, dynamic> gift) async {
    final text = AppLocalizations.of(context)!;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.giftRevoke),
        content: Text(text.giftRevokeExplanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.giftRevoke),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    await _perform(() async {
      final email = _subject!['email'] as String;
      await _request("gifts/${gift['id']}", method: 'DELETE');
      await _search(email);
      if (mounted) _message = text.adminSaved;
    });
  }

  Widget _confirmationPage(AppLocalizations text) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(toolbarHeight: 44),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(26, 0, 26, 36),
              children: [
                Text(r'$nap.', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 60),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Icon(
                      Icons.verified_user_outlined,
                      color: theme.colorScheme.onPrimary,
                      size: 29,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(text.securityHeading, style: theme.textTheme.displaySmall),
                const SizedBox(height: 18),
                Text(
                  text.securityEnterCode,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                ListenableBuilder(
                  listenable: Listenable.merge([_code, _codeFocus]),
                  builder: (context, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 54,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ExcludeSemantics(
                              child: Row(
                                children: [
                                  for (var index = 0; index < 6; index++) ...[
                                    if (index > 0) const SizedBox(width: 8),
                                    Expanded(
                                      child: Container(
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: theme.colorScheme.surface,
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(
                                            color:
                                                _codeFocus.hasFocus &&
                                                    _code.text.length == index
                                                ? theme.colorScheme.primary
                                                : theme
                                                      .colorScheme
                                                      .outlineVariant,
                                          ),
                                        ),
                                        child: Text(
                                          index < _code.text.length
                                              ? _code.text[index]
                                              : '–',
                                          style: theme.textTheme.headlineMedium,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            TextField(
                              controller: _code,
                              focusNode: _codeFocus,
                              enabled: !_busy,
                              keyboardType: TextInputType.number,
                              autofillHints: const [AutofillHints.oneTimeCode],
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              autocorrect: false,
                              enableSuggestions: false,
                              showCursor: false,
                              style: const TextStyle(color: Colors.transparent),
                              decoration: InputDecoration(
                                labelText: text.adminCode,
                                labelStyle: const TextStyle(
                                  color: Colors.transparent,
                                ),
                                floatingLabelBehavior:
                                    FloatingLabelBehavior.never,
                                border: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                              ),
                              onSubmitted: (_) {
                                if (_code.text.length == 6) _confirmOwner();
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: _busy || _code.text.length != 6
                            ? null
                            : _confirmOwner,
                        child: Text(text.adminConfirm),
                      ),
                    ],
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_message case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(message)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    if (!_confirmed) return _confirmationPage(text);
    final style = Theme.of(context).textTheme.titleLarge;
    final date = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final ads = _ads;
    final subject = _subject;
    return Scaffold(
      appBar: AppBar(title: Text(text.snapAdmin)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_message case final message?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(liveRegion: true, child: Text(message)),
            ),
          Text(text.adSettingsTitle, style: style),
          Text(text.adIntegrationPending),
          if (ads == null)
            TextButton(
              onPressed: _busy ? null : () => _perform(_loadAds),
              child: Text(text.financeRefresh),
            )
          else
            Form(
              key: _adsForm,
              child: Column(
                children: [
                  for (final (key, label) in [
                    ('enabled', text.adsEnabled),
                    ('native', text.adFormatNative),
                    ('interstitial', text.adFormatInterstitial),
                    ('rewarded', text.adFormatRewarded),
                  ])
                    SwitchListTile(
                      title: Text(label),
                      value: ads[key] as bool,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => ads[key] = value),
                    ),
                  _integer(_historyEvery, text.adHistoryFrequency, 10, 100),
                  _integer(_minutes, text.adInterval, 5, 120),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(text.adPlacements),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final location in AdvertisingPolicy.supported)
                        FilterChip(
                          selected: (ads['placements'] as List).contains(
                            location.name,
                          ),
                          label: Text(text.adPlacementLabel(location.name)),
                          onSelected: _busy
                              ? null
                              : (value) => setState(() {
                                  final choices = (ads['placements'] as List)
                                      .toSet();
                                  if (value) {
                                    choices.add(location.name);
                                  } else {
                                    choices.remove(location.name);
                                  }
                                  ads['placements'] = choices.toList();
                                }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(text.adPlatforms),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final (platform, label) in [
                        ('ios', 'iOS'),
                        ('android', 'Android'),
                      ])
                        FilterChip(
                          selected: (ads['platforms'] as List? ?? []).contains(
                            platform,
                          ),
                          label: Text(label),
                          onSelected: _busy
                              ? null
                              : (value) => setState(() {
                                  final choices =
                                      (ads['platforms'] as List? ?? []).toSet();
                                  if (value) {
                                    choices.add(platform);
                                  } else {
                                    choices.remove(platform);
                                  }
                                  ads['platforms'] = choices.toList();
                                }),
                        ),
                    ],
                  ),
                  TextFormField(
                    controller: _countries,
                    enabled: !_busy,
                    decoration: InputDecoration(labelText: text.adCountries),
                    validator: (_) =>
                        _countryCodes.any(
                          (country) => !RegExp(r'^[A-Z]{2}$').hasMatch(country),
                        )
                        ? text.authInvalid
                        : null,
                  ),
                  _integer(
                    _minBuild,
                    text.adFirstBuild,
                    1,
                    2147483647,
                    optional: true,
                  ),
                  _integer(
                    _maxBuild,
                    text.adLastBuild,
                    1,
                    2147483647,
                    optional: true,
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _saveAds,
                    child: Text(text.financeSave),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _perform(_loadAds),
                    child: Text(text.financeRefresh),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Text(text.giftTitle, style: style),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: text.authEmail),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => _perform(() async {
                    setState(() => _subject = null);
                    await _search(_email.text);
                  }),
            child: Text(text.adminFindUser),
          ),
          if (subject != null) ...[
            ListTile(
              title: Text(subject['email'] as String),
              trailing: IconButton(
                onPressed: _busy ? null : () => _editGift(subject),
                tooltip: text.giftGrant,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ),
            for (final gift
                in (subject['gifts'] as List).cast<Map<String, dynamic>>())
              ListTile(
                title: Text(gift['reason'] as String),
                subtitle: Text(
                  gift['revoked_at'] != null
                      ? text.giftRevoked
                      : gift['ends_at'] == null
                      ? text.plusNoExpiry
                      : date.format(
                          DateTime.parse(gift['ends_at'] as String).toLocal(),
                        ),
                ),
                trailing: gift['revoked_at'] != null
                    ? null
                    : PopupMenuButton<String>(
                        enabled: !_busy,
                        onSelected: (choice) {
                          if (choice == 'revoke') {
                            _revoke(gift);
                          } else {
                            _editGift(subject, gift: gift);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(text.giftEdit),
                          ),
                          PopupMenuItem(
                            value: 'revoke',
                            child: Text(text.giftRevoke),
                          ),
                        ],
                      ),
              ),
          ],
        ],
      ),
    );
  }

  Set<String> get _countryCodes => _countries.text
      .toUpperCase()
      .split(RegExp(r'[,\s]+'))
      .where((country) => country.isNotEmpty)
      .toSet();

  Widget _integer(
    TextEditingController controller,
    String label,
    int minimum,
    int maximum, {
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    enabled: !_busy,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(
      labelText: label,
      helperText: '$minimum–$maximum',
    ),
    validator: (input) {
      final raw = (input ?? '').trim();
      if (optional && raw.isEmpty) return null;
      final value = int.tryParse(raw);
      return value == null || value < minimum || value > maximum
          ? AppLocalizations.of(context)!.authInvalid
          : null;
    },
  );
}

class _GiftPage extends StatefulWidget {
  const _GiftPage({
    required this.email,
    required this.target,
    required this.gift,
    required this.save,
  });

  final String email;
  final String target;
  final Map<String, dynamic>? gift;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) save;

  @override
  State<_GiftPage> createState() => _GiftPageState();
}

class _GiftPageState extends State<_GiftPage> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _id = newLedgerId();
  final _now = DateTime.now();
  late DateTime _start = widget.gift == null
      ? _now
      : DateTime.parse(widget.gift!['starts_at'] as String).toLocal();
  late DateTime? _end = DateTime.tryParse(
    widget.gift?['ends_at'] as String? ?? '',
  )?.toLocal();
  late String _duration = widget.gift == null
      ? '30'
      : (_end == null ? 'forever' : 'date');
  Map<String, dynamic>? _pending;
  bool _busy = false;
  bool _failed = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _date(bool start) async {
    final now = _now;
    final earliest = start || _start.isBefore(now) ? now : _start;
    final selected = await showDatePicker(
      context: context,
      initialDate: earliest,
      firstDate: earliest,
      lastDate: DateTime(now.year + 10, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (start) {
        _start = selected.isBefore(now) ? now : selected;
      } else {
        _end = DateTime(selected.year, selected.month, selected.day + 1);
      }
    });
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final end = switch (_duration) {
      'forever' => null,
      'date' => _end,
      _ => (_start.isBefore(_now) ? _now : _start).add(
        Duration(days: int.parse(_duration)),
      ),
    };
    if (_duration != 'forever' && (end == null || !end.isAfter(_start))) {
      setState(() => _failed = true);
      return;
    }
    final payload = _pending ??= {
      if (widget.gift == null) ...{
        'id': _id,
        'user_id': widget.target,
        'starts_at': _start.toUtc().toIso8601String(),
      },
      'ends_at': end?.toUtc().toIso8601String(),
      'reason': _reason.text.trim(),
    };
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.save(payload);
      if (mounted) Navigator.pop(context);
    } catch (_) {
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
    final dates = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.gift == null ? text.giftGrant : text.giftEdit),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.email),
            ListTile(
              title: Text(text.giftStarts),
              subtitle: Text(dates.format(_start)),
              onTap: widget.gift != null || _pending != null
                  ? null
                  : () => _date(true),
            ),
            DropdownButtonFormField<String>(
              initialValue: _duration,
              decoration: InputDecoration(labelText: text.giftTerm),
              items: [
                for (final (value, label) in [
                  for (final days in [7, 30, 90, 180, 365])
                    ('$days', text.giftDays(days)),
                  ('date', text.giftExpiry),
                  ('forever', text.plusNoExpiry),
                ])
                  DropdownMenuItem(value: value, child: Text(label)),
              ],
              onChanged: _pending != null
                  ? null
                  : (value) => setState(() => _duration = value!),
            ),
            if (_duration == 'date')
              ListTile(
                title: Text(text.giftExpiry),
                subtitle: _end == null
                    ? null
                    : Text(
                        dates.format(
                          _end!.subtract(const Duration(seconds: 1)),
                        ),
                      ),
                onTap: _pending != null ? null : () => _date(false),
              ),
            TextFormField(
              controller: _reason,
              maxLength: 400,
              readOnly: _pending != null,
              decoration: InputDecoration(labelText: text.giftReason),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? text.authInvalid : null,
            ),
            if (_failed) Text(text.financeSaveFailed),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(text.financeSave),
            ),
          ],
        ),
      ),
    );
  }
}
