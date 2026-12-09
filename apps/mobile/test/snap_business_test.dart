import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_page.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets(
    'project entry retries with the same ID and refreshes the totals',
    (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var attempts = 0;
      Map<String, dynamic>? recorded;
      final requests = <Map<String, dynamic>>[];
      Future<Map<String, dynamic>> request(
        String path, {
        String? method,
        Map<String, dynamic>? payload,
      }) async {
        if (path == 'business/entries') {
          requests.add(payload!);
          if (++attempts == 1) throw const AuthFailure(503);
          return recorded = payload;
        }
        if (method == 'DELETE') {
          expect(path, 'business/entries/${recorded!['id']}');
          recorded = null;
          return {};
        }
        expect(path, 'business/overview');
        expect(payload?['since'], matches(r'^\d{4}-\d{2}-\d{2}$'));
        return {
          'items': [?recorded],
          'totals': [
            if (recorded != null)
              {
                'currency': 'EUR',
                'revenue': '1234',
                'expenses': '0',
                'taxes': '0',
                'profit': '1234',
              },
          ],
          'has_more': false,
        };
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
      expect(find.text('No project entries for this period.'), findsOneWidget);
      await tester.tap(find.text('Add project entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Note'),
        'Synthetic sale',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Currency code'),
        'EUR',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '12,34',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('Couldn’t save. Check the details and try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(requests, hasLength(2));
      expect(requests.last, requests.first);
      expect(recorded?['amount_minor'], 1234);
      expect(find.text('12.34 EUR'), findsNWidgets(2));
      expect(find.text('Synthetic sale'), findsOneWidget);
      await tester.tap(find.byTooltip('Void entry'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Void entry'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic sale'), findsNothing);
      expect(find.text('No project entries for this period.'), findsOneWidget);
    },
  );
}
