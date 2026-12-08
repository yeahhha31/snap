import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthFailure implements Exception {
  const AuthFailure(this.status);
  final int status;
}

class AuthClient {
  AuthClient(this.endpoint, {FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static AuthClient? fromEnvironment() {
    const value = String.fromEnvironment('SNAP_API_URL');
    final endpoint = Uri.tryParse(value);
    if (endpoint == null || endpoint.host.isEmpty) return null;
    final localHosts = {'localhost', '127.0.0.1', '10.0.2.2', '::1'};
    if (endpoint.scheme != 'https' &&
        (kReleaseMode ||
            endpoint.scheme != 'http' ||
            !localHosts.contains(endpoint.host))) {
      return null;
    }
    return AuthClient(endpoint);
  }

  static const _refreshKey = 'snap.auth.refresh';
  static const _ownerKey = 'snap.auth.owner';
  final Uri endpoint;
  final FlutterSecureStorage _storage;
  String? _accessToken;
  final sessionChanges = ValueNotifier<int>(0);

  void _sessionChanged() => sessionChanges.value++;

  Future<Map<String, dynamic>> _call(
    String path, {
    Map<String, dynamic>? payload,
    String? method,
    String? bearer,
    String? adminToken,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = endpoint.resolve('/api/v1/$path');
      final request = await client
          .openUrl(method ?? (payload == null ? 'GET' : 'POST'), uri)
          .timeout(const Duration(seconds: 8));
      request.followRedirects = false;
      if (bearer != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      }
      if (adminToken != null) {
        request.headers.set('X-Snap-Admin-Token', adminToken);
      }
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(payload));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AuthFailure(response.statusCode);
      }
      return body.isEmpty ? {} : jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?>? _restoring;

  Future<String?> restore() =>
      _restoring ??= _restoreSession().whenComplete(() {
        _restoring = null;
      });

  Future<String?> _restoreSession() async {
    if (_accessToken != null) {
      try {
        return await _email();
      } on AuthFailure catch (error) {
        if (error.status != 401) rethrow;
      }
    }
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null) return null;
    try {
      await _saveSession(
        await _call(
          'auth/session/refresh',
          payload: {'refresh_token': refresh},
        ),
      );
    } on AuthFailure catch (error) {
      if (error.status != 401) rethrow;
      _accessToken = null;
      await _storage.delete(key: _refreshKey);
      await _storage.delete(key: _ownerKey);
      _sessionChanged();
      return null;
    }
    return _email();
  }

  Future<void> startRegistration(String email) async {
    await _call('auth/register', payload: {'email': email});
  }

  Future<void> confirmRegistration(String token, String password) async {
    await _call(
      'auth/register/confirm',
      payload: {'token': token, 'password': password},
    );
  }

  Future<void> startReset(String email) async {
    await _call('auth/password/reset', payload: {'email': email});
  }

  Future<void> confirmReset(String token, String password) async {
    await _call(
      'auth/password/reset/confirm',
      payload: {'token': token, 'password': password},
    );
  }

  Future<String> login(String email, String password) async {
    final session = await _call(
      'auth/login',
      payload: {'email': email, 'password': password},
    );
    await _storage.delete(key: _ownerKey);
    await _saveSession(session);
    _sessionChanged();
    final authenticated = await _email();
    _sessionChanged();
    return authenticated;
  }

  Future<String> _email() async {
    final profile = await _call('auth/me', bearer: _accessToken);
    final scope = '${endpoint.origin}/${profile['id']}';
    await _storage.write(key: _ownerKey, value: scope);
    return profile['email'] as String;
  }

  Future<String?> rememberedOwner() => _storage.read(key: _ownerKey);

  Future<void> _saveSession(Map<String, dynamic> session) async {
    await _storage.write(
      key: _refreshKey,
      value: session['refresh_token'] as String,
    );
    _accessToken = session['access_token'] as String;
  }

  Future<Map<String, dynamic>> getSetup() => _authorized('setup');

  Future<Map<String, dynamic>> saveSetup(Map<String, dynamic> draft) =>
      _authorized('setup', payload: draft, method: 'PUT');

  Future<List<Map<String, dynamic>>> accounts() async =>
      (await _authorized('accounts'))['items'].cast<Map<String, dynamic>>();

  Future<Map<String, dynamic>> operations({int? before}) =>
      _authorized(before == null ? 'operations' : 'operations?before=$before');

  Future<void> createAccount(Map<String, dynamic> entry) async {
    await _authorized('accounts', payload: entry);
  }

  Future<void> updateAccount(String id, Map<String, dynamic> settings) async {
    await _authorized(
      'accounts/$id/settings',
      payload: settings,
      method: 'PUT',
    );
  }

  Future<void> recordOperation(
    Map<String, dynamic> entry, {
    String? owner,
  }) async {
    await _authorized('operations', payload: entry, owner: owner);
  }

  Future<Map<String, dynamic>> deviceSync(
    String owner, {
    Map<String, dynamic>? snapshot,
    int? baseRevision,
  }) => _authorized(
    'device-sync/${Uri.parse(owner).pathSegments.single}',
    owner: owner,
    method: snapshot == null ? 'GET' : 'PUT',
    payload: snapshot == null
        ? null
        : {'base_revision': baseRevision, 'snapshot': snapshot},
  );

  Future<Map<String, dynamic>> membership({required String owner}) =>
      _authorized('membership', owner: owner);

  Future<Map<String, dynamic>> confirmOwner(
    String code, {
    required String owner,
  }) => _authorized('admin/confirm', owner: owner, payload: {'code': code});

  Future<Map<String, dynamic>> ownerRequest(
    String path, {
    required String owner,
    required String adminToken,
    String? method,
    Map<String, dynamic>? payload,
  }) => _authorized(
    'admin/$path',
    owner: owner,
    method: method,
    payload: payload,
    adminToken: adminToken,
  );

  Future<Map<String, dynamic>> _authorized(
    String path, {
    Map<String, dynamic>? payload,
    String? method,
    String? owner,
    String? adminToken,
  }) async {
    if (_accessToken == null && await restore() == null) {
      throw const AuthFailure(401);
    }
    Future<Map<String, dynamic>> send() async {
      final token = _accessToken;
      if (owner != null &&
          (owner != await rememberedOwner() || token != _accessToken)) {
        throw const AuthFailure(401);
      }
      return _call(
        path,
        bearer: token,
        method: method,
        payload: payload,
        adminToken: adminToken,
      );
    }

    try {
      return await send();
    } on AuthFailure catch (error) {
      if (error.status != 401 || await restore() == null) rethrow;
      return send();
    }
  }

  Future<void> logout() async {
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh != null) {
      await _call('auth/session/logout', payload: {'refresh_token': refresh});
    }
    await _storage.delete(key: _refreshKey);
    await _storage.delete(key: _ownerKey);
    _accessToken = null;
    _sessionChanged();
  }
}
