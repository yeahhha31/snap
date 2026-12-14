import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_client.dart';

const developerFullAccess = bool.fromEnvironment('SNAP_DEVELOPER_FULL_ACCESS');

enum AdLocation {
  home,
  history,
  analytics,
  goals,
  debts,
  payments,
  launch,
  authentication,
  quickEntry,
  voice,
  widgets,
  watches,
  security,
  admin,
  business,
}

enum AdFormat { native, interstitial, rewarded }

class AdvertisingPolicy {
  AdvertisingPolicy.fromJson(Map<String, dynamic> json)
    : enabled = json['enabled'] as bool,
      native = json['native'] as bool,
      interstitial = json['interstitial'] as bool,
      rewarded = json['rewarded'] as bool,
      historyEvery = json['history_every'] as int,
      minimumIntervalMinutes = json['minimum_interval_minutes'] as int,
      placements = (json['placements'] as List).whereType<String>().toSet(),
      platforms = (json['platforms'] as List? ?? [])
          .whereType<String>()
          .toSet(),
      countries = (json['countries'] as List? ?? [])
          .whereType<String>()
          .toSet(),
      minBuild = json['min_build'] as int?,
      maxBuild = json['max_build'] as int?;

  final bool enabled;
  final bool native;
  final bool interstitial;
  final bool rewarded;
  final int historyEvery;
  final int minimumIntervalMinutes;
  final Set<String> placements;
  final Set<String> platforms;
  final Set<String> countries;
  final int? minBuild;
  final int? maxBuild;

  static const supported = {
    AdLocation.home,
    AdLocation.history,
    AdLocation.analytics,
    AdLocation.goals,
    AdLocation.debts,
    AdLocation.payments,
  };

  bool permits({
    required AdFormat format,
    required AdLocation location,
    required bool consented,
    required bool plus,
    required DateTime now,
    int historyPosition = 0,
    bool completedAction = false,
    bool optedInToReward = false,
    DateTime? lastInterstitial,
    String? platform,
    String? country,
    int? buildNumber,
  }) {
    if (!enabled ||
        !consented ||
        plus ||
        !supported.contains(location) ||
        !placements.contains(location.name) ||
        (platforms.isNotEmpty && !platforms.contains(platform)) ||
        (countries.isNotEmpty && !countries.contains(country?.toUpperCase())) ||
        (minBuild != null &&
            (buildNumber == null || buildNumber < minBuild!)) ||
        (maxBuild != null &&
            (buildNumber == null || buildNumber > maxBuild!))) {
      return false;
    }
    return switch (format) {
      AdFormat.native =>
        native &&
            (location != AdLocation.history ||
                (historyEvery >= 10 &&
                    historyPosition > 0 &&
                    historyPosition % historyEvery == 0)),
      AdFormat.interstitial =>
        interstitial &&
            completedAction &&
            (lastInterstitial == null ||
                now.difference(lastInterstitial) >=
                    Duration(minutes: minimumIntervalMinutes.clamp(5, 120))),
      AdFormat.rewarded => rewarded && optedInToReward,
    };
  }
}

class Membership {
  Membership.fromJson(Map<String, dynamic> json)
    : plus = json['tier'] == 'plus',
      owner = json['owner'] == true,
      expiresAt = DateTime.tryParse(json['expires_at'] as String? ?? ''),
      sources = (json['sources'] as List).whereType<String>().toList(),
      ads = AdvertisingPolicy.fromJson(json['ads'] as Map<String, dynamic>);

  final bool plus;
  final bool owner;
  final DateTime? expiresAt;
  final List<String> sources;
  final AdvertisingPolicy ads;

  bool isPlusAt(DateTime now) =>
      plus && (expiresAt == null || now.isBefore(expiresAt!));
}

class MembershipAccess extends ChangeNotifier {
  MembershipAccess(this.auth) {
    auth.sessionChanges.addListener(_identityChanged);
    _refreshTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => refresh(),
    );
    unawaited(refresh());
  }

  final AuthClient auth;
  late final Timer _refreshTimer;
  Membership? _membership;
  String? _owner;
  DateTime? _verifiedAt;
  int _request = 0;
  bool _disposed = false;
  bool loading = false;
  bool failed = false;

  Membership? get current {
    final verifiedAt = _verifiedAt;
    return verifiedAt != null &&
            DateTime.now().difference(verifiedAt) < const Duration(minutes: 5)
        ? _membership
        : null;
  }

  String? get account => _owner;
  bool get plus => current?.isPlusAt(DateTime.now()) == true;

  void _identityChanged() {
    _membership = null;
    _owner = null;
    _verifiedAt = null;
    unawaited(refresh());
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final request = ++_request;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      final owner = await auth.rememberedOwner();
      if (_disposed || request != _request) return;
      if (_owner != owner) {
        _membership = null;
        _verifiedAt = null;
        _owner = owner;
      }
      if (owner == null) return;
      final data = await auth.membership(owner: owner);
      final next = Membership.fromJson(data);
      if (_disposed || request != _request) return;
      _membership = next;
      _verifiedAt = DateTime.now();
    } catch (error) {
      if (_disposed || request != _request) return;
      failed = true;
      if (error is AuthFailure && {401, 403}.contains(error.status)) {
        _membership = null;
        _verifiedAt = null;
      }
    } finally {
      if (!_disposed && request == _request) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _refreshTimer.cancel();
    auth.sessionChanges.removeListener(_identityChanged);
    super.dispose();
  }
}
