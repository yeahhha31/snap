import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/membership.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/snap_reminders.dart';

class _LocalLedger extends LocalLedger {
  _LocalLedger() : super(() async => throw UnsupportedError('Test only'));

  @override
  Future<LedgerSnapshot?> read() async => null;
}

class _BusinessAuth extends AuthClient {
  _BusinessAuth() : super(Uri.parse('https://snap.example.test'));
  String? identity = 'fixture-owner';

  @override
  Future<String?> rememberedOwner() async => identity;

  @override
  Future<Map<String, dynamic>> membership({required String owner}) async => {
    'tier': 'plus',
    'owner': owner == 'fixture-owner',
    'sources': <String>[],
    'ads': {
      'enabled': false,
      'native': false,
      'interstitial': false,
      'rewarded': false,
      'history_every': 12,
      'minimum_interval_minutes': 7,
      'placements': <String>[],
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> waitForRefresh() =>
      Future<void>.delayed(const Duration(milliseconds: 500));

  test('owner dates are removed when cleared or signed out', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({'snap_reminders_enabled': true});
    final prefs = await SharedPreferences.getInstance();
    final ledger = _LocalLedger();
    final auth = _BusinessAuth();
    final access = MembershipAccess(auth);
    final reminders = SnapReminders(ledger, prefs, membership: access);
    addTearDown(() {
      reminders.dispose();
      access.dispose();
      ledger.dispose();
    });
    final native = <List<Map<Object?, Object?>>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SnapReminders.channel, (call) async {
      expect(call.method, 'replaceReminders');
      native.add((call.arguments as List).cast<Map<Object?, Object?>>());
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SnapReminders.channel, null),
    );

    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 1);
    final iso = day.toIso8601String().substring(0, 10);
    final payload = {
      'expenses': [iso, iso, 'invalid'],
      'payouts': [iso],
    };
    reminders.setLocale(const Locale('en'));
    await Future<void>.delayed(Duration.zero);
    expect(reminders.canShowBusinessSettings, isTrue);
    expect(reminders.kinds, isNot(contains(ReminderKind.businessExpenses)));
    expect(reminders.kinds, isNot(contains(ReminderKind.businessPayouts)));
    await reminders.setKind(ReminderKind.businessExpenses, true);
    await reminders.setKind(ReminderKind.businessPayouts, true);
    await reminders.cacheBusinessDates('fixture-owner', payload);
    await waitForRefresh();
    expect(native.last.map((row) => row['body']), [
      'Recurring business expenses',
      'Overdue business payouts',
    ]);
    expect(
      native.last.first['when'],
      DateTime(day.year, day.month, day.day, 9).millisecondsSinceEpoch,
    );

    await reminders.cacheBusinessDates('fixture-owner', {
      'expenses': [],
      'payouts': [iso],
    });
    await waitForRefresh();
    expect(native.last.single['body'], 'Overdue business payouts');

    auth.identity = null;
    auth.sessionChanges.value++;
    await Future<void>.delayed(Duration.zero);
    await waitForRefresh();
    expect(native.last, isEmpty);
  });
}
