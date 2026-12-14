import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/finance_page.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets(
    'goal funding uses selected account balance and allows manual input',
    (tester) async {
      JournalEntry? saved;
      await tester.pumpWidget(
        MaterialApp(
          theme: snapTheme(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: FinanceEditor(
            accounts: const [
              {
                'id': 'cash',
                'name': 'Cash',
                'currency': 'USD',
                'balance_minor': 12345,
              },
              {
                'id': 'goal',
                'name': 'Goal',
                'currency': 'USD',
                'balance_minor': 0,
              },
            ],
            account: false,
            initialKind: 'transfer',
            initialDestination: 'goal',
            createAccount: (_) async {},
            updateAccount: (_, _) async {},
            record: (entry) async {
              saved = entry;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0.00'), findsOneWidget);
      expect(find.text('USD'), findsNothing);
      await tester.tap(find.text('Entire balance'));
      await tester.pumpAndSettle();
      expect(find.text('123.45'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '2.50',
      );
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tapAt(const Offset(12, 100));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('2.50'), findsOneWidget);

      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(saved?['amount_minor'], 250);
      expect(saved?['destination_id'], 'goal');
    },
  );
  testWidgets(
    'goal currency wheel chooses a code and still allows manual entry',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: snapTheme(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: FinanceEditor(
            accounts: const [],
            account: true,
            goal: true,
            createAccount: (_) async {},
            updateAccount: (_, _) async {},
            record: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Choose currency'));
      await tester.pumpAndSettle();
      expect(find.text('USD'), findsWidgets);
      expect(find.text('EUR'), findsWidgets);
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Enter currency code'),
            )
            .controller!
            .text,
        'USD',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Enter currency code'),
        'NOK',
      );
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Enter currency code'),
            )
            .controller!
            .text,
        'NOK',
      );
    },
  );
}
