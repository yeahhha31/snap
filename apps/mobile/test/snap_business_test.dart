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

  testWidgets('a project category filters the journal and can be changed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1350);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final entry = <String, dynamic>{
      'id': 'expense',
      'kind': 'expense',
      'currency': 'EUR',
      'amount_minor': 5000,
      'booked_on': '2026-12-09',
      'description': 'Synthetic development bill',
      'expense_category': 'servers',
    };
    final requests = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/entries/expense/category') {
        expect(method, 'PUT');
        expect(payload, {
          'expense_category': 'custom',
          'custom_category': 'Cloud credits',
        });
        entry.addAll(payload!);
        return entry;
      }
      expect(path, 'business/overview');
      requests.add(payload!);
      return {
        'items': [
          if (payload['expense_category'] == null ||
              payload['expense_category'] == entry['expense_category'])
            Map<String, dynamic>.from(entry),
        ],
        'totals': [
          {
            'currency': 'EUR',
            'revenue': '0',
            'expenses': '5000',
            'taxes': '0',
            'profit': '-5000',
          },
        ],
        'expense_categories': [
          {
            'currency': 'EUR',
            'amount_minor': '5000',
            'category': entry['expense_category'],
            'custom_category': entry['custom_category'],
            'count': 1,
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
    await tester.tap(find.text('Expenses by category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Servers'));
    await tester.pumpAndSettle();
    expect(requests.last['expense_category'], 'servers');
    expect(requests.last['expense_currency'], 'EUR');
    expect(find.text('Servers · EUR'), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change category'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<String>, 'Servers'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom category').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Custom category name'),
      'Cloud credits',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic development bill'), findsNothing);
    final chip = tester.widget<InputChip>(find.byType(InputChip));
    chip.onDeleted!();
    await tester.pumpAndSettle();
    expect(requests.last['expense_category'], isNull);
    expect(find.text('Synthetic development bill'), findsOneWidget);
    expect(find.textContaining('Expense · Cloud credits'), findsOneWidget);
  });

  testWidgets('a project entry can use the currency of a selected account', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? recorded;
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/accounts') {
        return {
          'items': [
            {'id': 'euro', 'name': 'Euro bank', 'currency': 'EUR'},
          ],
        };
      }
      if (path == 'business/entries') return recorded = payload!;
      expect(path, 'business/overview');
      return {
        'items': [
          if (recorded case final entry?)
            {...entry, 'account_name': 'Euro bank'},
        ],
        'totals': [],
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
    await tester.tap(find.text('Add project entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Without account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Euro bank · EUR'));
    await tester.pumpAndSettle();
    final currency = find.widgetWithText(TextFormField, 'Currency code');
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: currency, matching: find.byType(EditableText)),
          )
          .readOnly,
      isTrue,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Note'),
      'Linked sale',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount'),
      '12,34',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(recorded, containsPair('account_id', 'euro'));
    expect(recorded, containsPair('currency', 'EUR'));
    expect(recorded, containsPair('amount_minor', 1234));
    expect(find.textContaining('Euro bank ·'), findsOneWidget);
  });

  testWidgets(
    'exchange differences show gains, losses and unvalued transfers',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: snapTheme(Brightness.dark),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: SnapBusinessPage(
            request: (path, {method, payload}) async {
              expect(path, 'business/overview');
              return {
                'items': [],
                'totals': [],
                'has_more': false,
                'fx_differences': [
                  {
                    'currency': 'EUR',
                    'gain_minor': '250',
                    'loss_minor': '350',
                    'net_minor': '-100',
                    'unvalued': 1,
                  },
                ],
              };
            },
            onBack: () {},
            onAccessExpired: () => fail('Unexpected access expiry'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exchange differences'));
      await tester.pumpAndSettle();
      expect(find.text('−1.00 EUR'), findsOneWidget);
      expect(find.textContaining('Gain · 2.50 EUR'), findsOneWidget);
      expect(find.textContaining('Loss · 3.50 EUR'), findsOneWidget);
      expect(find.textContaining('Without carrying value · 1'), findsOneWidget);
    },
  );
}
