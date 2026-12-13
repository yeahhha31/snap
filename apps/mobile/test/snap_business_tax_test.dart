import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_tax.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets('Snap Tax shows the estimate, reserve and recorded payment', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var reserved = 0;
    var paid = 0;
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/tax/tax-1/reserve') {
        expect(method, 'PUT');
        reserved = payload!['amount_minor'] as int;
        return {};
      }
      if (path == 'business/tax/tax-1/payments') {
        expect(method, 'POST');
        paid = payload!['amount_minor'] as int;
        reserved -= paid;
        expect(payload['id'], isA<String>());
        expect(payload['paid_on'], matches(r'^\d{4}-\d{2}-\d{2}$'));
        return {};
      }
      expect(path, 'business/tax?offset=0');
      return {
        'items': [
          {
            'id': 'tax-1',
            'name': 'Synthetic tax',
            'due_on': '2020-12-01',
            'estimated_minor': 1250,
            'reserved_minor': reserved,
            'paid_minor': paid.toString(),
            'currency': 'EUR',
            'cadence': 'quarterly',
            'reminder_days': 3,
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
        home: SnapBusinessTax(
          request: request,
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment overdue'), findsOneWidget);
    await tester.tap(find.text('Synthetic tax'));
    await tester.pumpAndSettle();
    expect(find.text('Estimated tax · 12.50 EUR'), findsOneWidget);
    await tester.tap(find.text('Set tax reserve'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount · EUR'),
      '10,00',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(reserved, 1000);
    if (find.text('Record tax payment').evaluate().isEmpty) {
      await tester.tap(find.text('Synthetic tax'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Record tax payment'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount · EUR'),
      '4,00',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    if (find.text('Estimated tax · 12.50 EUR').evaluate().isEmpty) {
      await tester.tap(find.text('Synthetic tax'));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Reserved · 6.00 EUR'), findsOneWidget);
    expect(find.textContaining('Tax paid · 4.00 EUR'), findsOneWidget);
  });
}
