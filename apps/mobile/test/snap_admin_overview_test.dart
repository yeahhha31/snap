import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/membership.dart';
import 'package:snap_mobile/snap_admin_page.dart';
import 'package:snap_mobile/theme.dart';

class _OwnerFixture extends AuthClient {
  _OwnerFixture() : super(Uri.parse('https://snap.example.test'));
  String? identity = 'fixture-owner';
  final paths = <String>[];

  @override
  Future<String?> rememberedOwner() async => identity;

  @override
  Future<Map<String, dynamic>> membership({required String owner}) async => {
    'tier': 'plus',
    'owner': true,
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

  @override
  Future<Map<String, dynamic>> confirmOwner(
    String code, {
    required String owner,
  }) async {
    expect(owner, identity);
    expect(code, '123456');
    return {
      'token': 'fixture-step-up',
      'expires_at': DateTime.now()
          .add(const Duration(minutes: 5))
          .toIso8601String(),
    };
  }

  @override
  Future<Map<String, dynamic>> ownerRequest(
    String path, {
    required String owner,
    required String adminToken,
    String? method,
    Map<String, dynamic>? payload,
  }) async {
    expect(owner, identity);
    expect(adminToken, 'fixture-step-up');
    paths.add(path);
    if (path == 'overview') {
      expect(
        DateTime.parse(payload!['until'] as String)
            .isAfter(DateTime.parse(payload['since'] as String)),
        isTrue,
      );
      return {
        'users': 37,
        'registrations': 5,
        'plus': 4,
        'free': 33,
        'gifts': 2,
        'trials': 1,
      };
    }
    expect(path, 'business/overview');
    return {'items': [], 'totals': [], 'has_more': false};
  }
}

void main() {
  testWidgets(
    'Owner confirmation opens live counts and protects Snap Business',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = _OwnerFixture();
      final access = MembershipAccess(client);
      await tester.pumpWidget(
        MaterialApp(
          theme: snapTheme(Brightness.dark),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: SnapAdminPage(access: access),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('37'), findsNothing);
      expect(client.paths, isEmpty);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm Owner'));
      await tester.pumpAndSettle();
      expect(find.text('37'), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);

      await tester.tap(find.text('Snap Business'));
      await tester.pumpAndSettle();
      expect(find.text('No project entries for this period.'), findsOneWidget);
      expect(client.paths, ['overview', 'business/overview']);

      client.identity = null;
      client.sessionChanges.value++;
      await tester.pumpAndSettle();
      expect(find.text('Snap Business'), findsNothing);
      expect(find.text('37'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Confirm Owner'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      access.dispose();
    },
  );
}
