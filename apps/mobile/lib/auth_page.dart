import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'l10n/app_localizations.dart';
import 'setup_page.dart';

enum _Mode { login, register, registerConfirm, reset, resetConfirm }

class AuthPage extends StatefulWidget {
  const AuthPage({super.key, required this.client});

  final AuthClient client;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _token = TextEditingController();
  _Mode _mode = _Mode.login;
  String? _account;
  String? _notice;
  bool _busy = false;

  AppLocalizations get text => AppLocalizations.of(context)!;
  bool get _confirmation =>
      _mode == _Mode.registerConfirm || _mode == _Mode.resetConfirm;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _perform(() async {
          final account = await widget.client.restore();
          if (mounted) setState(() => _account = account);
        });
      }
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _token.dispose();
    super.dispose();
  }

  void _switch(_Mode mode) {
    setState(() {
      _mode = mode;
      _notice = null;
      _password.clear();
      _token.clear();
    });
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on AuthFailure catch (failure) {
      if (mounted) {
        setState(
          () => _notice = switch (failure.status) {
            429 => text.authRateLimit,
            400 || 401 || 422 => text.authInvalid,
            _ => text.authUnavailable,
          },
        );
      }
    } on Exception {
      if (mounted) setState(() => _notice = text.authUnavailable);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final email = _email.text.trim();
    final password = _password.text;
    final token = _token.text.trim();
    await _perform(() async {
      switch (_mode) {
        case _Mode.login:
          final account = await widget.client.login(email, password);
          if (mounted) {
            _password.clear();
            setState(() => _account = account);
            final draft = await widget.client.getSetup();
            if (mounted && draft['completed'] != true) {
              await _openSetup(draft);
            }
          }
        case _Mode.register:
          await widget.client.startRegistration(email);
          if (mounted) _switch(_Mode.registerConfirm);
        case _Mode.reset:
          await widget.client.startReset(email);
          if (mounted) _switch(_Mode.resetConfirm);
        case _Mode.registerConfirm:
          await widget.client.confirmRegistration(token, password);
          if (mounted) {
            _switch(_Mode.login);
            setState(() => _notice = text.authConfirmed);
          }
        case _Mode.resetConfirm:
          await widget.client.confirmReset(token, password);
          if (mounted) {
            _switch(_Mode.login);
            setState(() => _notice = text.authConfirmed);
          }
      }
    });
  }

  Future<void> _openSetup(Map<String, dynamic> draft) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (_) => SetupPage(client: widget.client, draft: draft),
        ),
      );

  bool _missing(String? value) => value == null || value.trim().isEmpty;

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      _Mode.login => text.authLogin,
      _Mode.register => text.authRegister,
      _Mode.reset => text.authReset,
      _Mode.registerConfirm || _Mode.resetConfirm => text.authConfirm,
    };
    return Scaffold(
      appBar: AppBar(title: Text(text.authAccount)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _account ?? title,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    if (_busy) const LinearProgressIndicator(),
                    if (_notice case final notice?) ...[
                      const SizedBox(height: 12),
                      Semantics(liveRegion: true, child: Text(notice)),
                    ],
                    const SizedBox(height: 24),
                    if (_account != null) ...[
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _perform(() async {
                                final draft = await widget.client.getSetup();
                                if (mounted) await _openSetup(draft);
                              }),
                        child: Text(text.setupTitle),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _perform(() async {
                                await widget.client.logout();
                                if (mounted) setState(() => _account = null);
                              }),
                        child: Text(text.authLogout),
                      ),
                    ] else ...[
                      if (_confirmation) ...[
                        Text(text.authCheckEmail),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _token,
                          enabled: !_busy,
                          autocorrect: false,
                          decoration: InputDecoration(labelText: text.authCode),
                          validator: (value) =>
                              _missing(value) ? text.authInvalid : null,
                        ),
                        const SizedBox(height: 12),
                      ] else
                        TextFormField(
                          controller: _email,
                          enabled: !_busy,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.email],
                          decoration: InputDecoration(
                            labelText: text.authEmail,
                          ),
                          validator: (value) =>
                              _missing(value) || !value!.contains('@')
                              ? text.authInvalid
                              : null,
                        ),
                      if (_mode == _Mode.login || _confirmation) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: true,
                          autofillHints: [
                            _confirmation
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          decoration: InputDecoration(
                            labelText: text.authPassword,
                            helperText: _confirmation
                                ? text.authPasswordHint
                                : null,
                          ),
                          validator: (value) =>
                              value == null ||
                                  value.runes.length < 12 ||
                                  value.runes.length > 128
                              ? text.authInvalid
                              : null,
                        ),
                      ],
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: Text(title),
                      ),
                      if (_mode == _Mode.login) ...[
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _switch(_Mode.register),
                          child: Text(text.authRegister),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _switch(_Mode.reset),
                          child: Text(text.authReset),
                        ),
                      ] else
                        TextButton(
                          onPressed: _busy ? null : () => _switch(_Mode.login),
                          child: Text(text.authLogin),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
