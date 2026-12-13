import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_payouts.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets('a partial payout accepts only the open amount', (tester) async {
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var received = 3001;
    final receipts = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/accounts') {
        return {
          'items': [
            {'id': 'euro', 'name': 'Euro bank', 'currency': 'EUR'},
            {'id': 'usd', 'name': 'Dollar bank', 'currency': 'USD'},
          ],
        };
      }
      if (path == 'business/payouts/example/receipts') {
        receipts.add(payload!);
        received += payload['amount_minor'] as int;
        return payload;
      }
      expect(path, 'business/payouts/list');
      expect(payload?['since'], '2026-12-01');
      expect(payload?['through'], '2026-12-09');
      return {
        'items': [
          {
            'id': 'example',
            'source': 'Synthetic marketplace',
            'period_start': '2026-11-01',
            'period_end': '2026-11-30',
            'currency': 'EUR',
            'gross_minor': 12501,
            'fee_minor': 501,
            'withholding_minor': 1000,
            'expected_minor': 11000,
            'received_minor': received,
            'state': 'pending',
            'status': received == 11000 ? 'received' : 'partial',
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
        home: SnapBusinessPayouts(
          window: (from: DateTime(2026, 12, 1), through: DateTime(2026, 12, 9)),
          request: request,
          onBack: () {},
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Partially received · 110.00 EUR'), findsOneWidget);
    await tester.tap(find.text('Synthetic marketplace'));
    await tester.pumpAndSettle();
    expect(find.text('30.01 EUR'), findsOneWidget);
    await tester.tap(find.text('Record receipt'));
    await tester.pumpAndSettle();
    final amount = find.widgetWithText(TextFormField, 'Amount · EUR');
    await tester.enterText(amount, '80.00');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(receipts, isEmpty);

    await tester.tap(find.text('Without account'));
    await tester.pumpAndSettle();
    expect(find.text('Dollar bank · USD'), findsNothing);
    await tester.tap(find.text('Euro bank · EUR'));
    await tester.pumpAndSettle();
    await tester.enterText(amount, '79,99');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(receipts.single['amount_minor'], 7999);
    expect(receipts.single['account_id'], 'euro');
    expect(find.text('Received · 110.00 EUR'), findsOneWidget);
    expect(find.text('Record receipt'), findsNothing);
  });
}
