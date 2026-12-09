import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_plus_page.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  Future<void> openPreview(WidgetTester tester, {required bool preview}) async {
    tester.view.physicalSize = const Size(430, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: snapTheme(Brightness.dark),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        locale: const Locale('en'),
        home: SnapPlusPage(designPreview: preview),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('plan preview keeps annual pricing on the website tab', (
    tester,
  ) async {
    await openPreview(tester, preview: true);
    expect(find.text('6 months'), findsOneWidget);
    expect(find.text('12 months'), findsNothing);
    final one = tester.getRect(find.widgetWithText(ListTile, '1 month'));
    final three = tester.getRect(find.widgetWithText(ListTile, '3 months'));
    expect(three.top - one.bottom, snapCardGap);
    expect(find.text(r'Then $12.99 for 6 months'), findsOneWidget);

    await tester.tap(find.text('Website'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12 months'));
    await tester.pumpAndSettle();
    expect(find.text(r'Then $19.99 for 12 months'), findsOneWidget);
    final purchase = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Try 7 days free'),
    );
    expect(purchase.onPressed, isNull);

    await tester.tap(find.text('In app'));
    await tester.pumpAndSettle();
    expect(find.text('12 months'), findsNothing);
    expect(find.text(r'Then $12.99 for 6 months'), findsOneWidget);
  });

  testWidgets('ordinary builds never display example prices', (tester) async {
    await openPreview(tester, preview: false);
    expect(find.text(r'$12.99'), findsNothing);
    expect(find.text('Try 7 days free'), findsNothing);
    expect(find.text('Continue for free'), findsOneWidget);
  });
}
