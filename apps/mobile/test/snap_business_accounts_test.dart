import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_accounts.dart';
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

  testWidgets('a cross-currency transfer retries safely and reloads balances', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var transferred = false;
    final sent = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/accounts') {
        return {
          'items': [
            {
              'id': 'euro',
              'name': 'Euro bank',
              'kind': 'bank',
              'currency': 'EUR',
              'opening_minor': 3000,
              'balance_minor': transferred ? '1716' : '3000',
            },
            {
              'id': 'yen',
              'name': 'Yen cash',
              'kind': 'cash',
              'currency': 'JPY',
              'opening_minor': 500,
              'balance_minor': transferred ? '2500' : '500',
            },
          ],
        };
      }
      expect(path, 'business/accounts/transfers');
      sent.add(payload!);
      transferred = true;
      if (sent.length == 1) throw const AuthFailure(503);
      return payload;
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: snapTheme(Brightness.dark),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SnapBusinessAccounts(
          request: request,
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transfer'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount · EUR'),
      '12,34',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount received · JPY'),
      '2000',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Carrying value · JPY'),
      '1900',
    );
    final fee = find.widgetWithText(TextFormField, 'Bank fees · EUR');
    await tester.enterText(fee, '18,00');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.text('Insufficient balance'), findsOneWidget);
    await tester.enterText(fee, '0,50');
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
    expect(sent.last, containsPair('source_id', 'euro'));
    expect(sent.last, containsPair('destination_id', 'yen'));
    expect(sent.last, containsPair('amount_minor', 1234));
    expect(sent.last, containsPair('received_minor', 2000));
    expect(sent.last, containsPair('fee_minor', 50));
    expect(sent.last, containsPair('carrying_minor', 1900));
    expect(find.text('17.16 EUR'), findsOneWidget);
    expect(find.text('2,500 JPY'), findsOneWidget);
  });

  testWidgets('reserving and releasing funds updates the available balance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? reserve;
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/accounts') {
        return {
          'items': [
            {
              'id': 'euro',
              'name': 'Euro bank',
              'kind': 'bank',
              'currency': 'EUR',
              'opening_minor': 3000,
              'balance_minor': '3000',
              'reserved_minor': reserve == null ? '0' : '1000',
              'available_minor': reserve == null ? '3000' : '2000',
            },
          ],
        };
      }
      const pathPrefix = 'business/accounts/euro/reserves';
      if (path == pathPrefix) {
        return {
          'items': [?reserve],
        };
      }

      if (method == 'PUT') {
        expect(path, '$pathPrefix/${payload!['id']}');
        expect(payload['amount_minor'], 1000);
        return reserve = payload;
      }
      expect(method, 'DELETE');
      expect(path, '$pathPrefix/${reserve!['id']}');
      reserve = null;
      return {};
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: snapTheme(Brightness.dark),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SnapBusinessAccounts(
          request: request,
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Euro bank'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Reserve purpose'),
      'Tax',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount · EUR'),
      '10',
    );
    await tester.tap(find.text('Reserve funds'));
    await tester.pumpAndSettle();
    expect(find.text('Tax'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('30.00 EUR'), findsOneWidget);
    expect(find.textContaining('Reserved · 10.00 EUR'), findsOneWidget);
    expect(find.textContaining('Available · 20.00 EUR'), findsOneWidget);
    await tester.tap(find.text('Euro bank'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Release reserve'));
    await tester.pumpAndSettle();
    expect(find.text('No active reserves'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reserved ·'), findsNothing);
    expect(find.text('30.00 EUR'), findsOneWidget);
  });
}
