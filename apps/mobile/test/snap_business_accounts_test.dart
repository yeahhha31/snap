import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_page.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets(
    'a business account preserves currency and opening balance on retry',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sent = <Map<String, dynamic>>[];
      Future<Map<String, dynamic>> request(
        String path, {
        String? method,
        Map<String, dynamic>? payload,
      }) async {
        if (path == 'business/overview') {
          return {'items': [], 'totals': [], 'has_more': false};
        }
        expect(path, 'business/accounts');
        if (payload == null) return {'items': []};
        sent.add(payload);
        if (sent.length == 1) throw const AuthFailure(503);
        return payload;
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: snapTheme(Brightness.dark),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: SnapBusinessPage(
            request: request,
            onBack: () {},
            onAccessExpired: () => fail('Unexpected access expiry'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Business accounts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add account'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Account name'),
        'Operations',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Currency code'),
        'eur',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Opening balance'),
        '-12,34',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('Couldn’t save. Check the details and try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(sent, hasLength(2));
      expect(sent.last, sent.first);
      expect(sent.last['currency'], 'EUR');
      expect(sent.last['opening_minor'], -1234);
      expect(find.text('Operations'), findsOneWidget);
      expect(find.text('−12.34 EUR'), findsOneWidget);
    },
  );
}
