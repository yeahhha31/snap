import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/main.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets(
    'an offline installation records expenses, payments and debt settlements',
    (tester) async {
      tester.view.physicalSize = const Size(430, 930);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late Directory directory;
      late OfflineJournal journal;
      final ledger = LocalLedger(() async => journal);
      await tester.runAsync(() async {
        sqfliteFfiInit();
        directory = await Directory.systemTemp.createTemp('snap-app-');
        journal = OfflineJournal.open(
          '${directory.path}/snap.db',
          await AesGcm.with256bits().newSecretKey(),
          factory: databaseFactoryFfi,
        );
      });
      addTearDown(() async {
        await journal.close();
        await directory.delete(recursive: true);
      });

      Future<void> waitFor(Finder result) async {
        for (
          var attempt = 0;
          attempt < 60 && result.evaluate().isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(result, findsWidgets);
        await tester.pump(const Duration(milliseconds: 350));
      }

      Future<void> waitForText(String label) => waitFor(find.text(label));

      SharedPreferences.setMockInitialValues({
        'welcomed': true,
        'language': 'en',
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        await tester.pumpWidget(SnapApp(preferences: prefs, ledger: ledger));
      });
      await waitForText('Add account');
      await tester.tap(find.widgetWithText(FilledButton, 'Add account'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Cash');
      await tester.enterText(find.byType(TextFormField).at(1), 'EUR');
      await tester.enterText(find.byType(TextFormField).at(2), '20.00');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      });
      await waitFor(find.byKey(const ValueKey('quick-entry')));
      await waitFor(find.text('20.00  EUR', findRichText: true));

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('quick-entry')));
      });
      await waitForText('Expense');
      await tester.runAsync(() async {
        await tester.tap(find.text('Expense'));
      });
      await waitForText('Amount');
      await tester.enterText(find.byType(TextFormField).first, '3.50');
      await tester.enterText(find.byType(TextFormField).last, 'Coffee');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      });
      await waitFor(find.text('16.50  EUR', findRichText: true));
      await tester.pumpAndSettle();
      final recentCoffee = find.widgetWithText(ListTile, 'Coffee');
      await tester.scrollUntilVisible(
        recentCoffee.hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        tester.widget<ListTile>(recentCoffee).shape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(recentCoffee.hitTestable());
      await waitForText('−3.50 EUR');
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('−3.50 EUR'), findsOneWidget);
      expect(find.text('Expenses for the day: 3.50 EUR'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Coffee'));
      await tester.pumpAndSettle();
      for (final label in ['Category', 'Title', 'Tags']) {
        expect(find.widgetWithText(ListTile, label), findsOneWidget);
      }
      final edit = find.text('Edit transaction');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await waitForText('Tags (comma-separated)');
      expect(find.text('Category'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title'),
        'Coffee',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Tags (comma-separated)'),
        'morning',
      );
      final saveMetadata = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveMetadata);
      await tester.runAsync(() async => tester.tap(saveMetadata));
      await waitFor(find.widgetWithText(ListTile, 'Coffee').hitTestable());
      await tester.runAsync(() async {
        final entry = (await ledger.read())!.operations.single;
        expect(entry['name'], 'Coffee');
        expect(entry['tags'], ['morning']);
        expect(entry['note'], 'Coffee');
      });
      await tester.enterText(find.byType(TextField), 'unmatched');
      await tester.pumpAndSettle();
      expect(find.text('No matching transactions'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Clear filters'));
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Sort by date'), findsOneWidget);
      expect(find.text('Newest first'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Apply filters'));
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      await tester.tap(find.text('Home'));
      await waitFor(find.byKey(const ValueKey('quick-entry')).hitTestable());
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Planned payments'));
      });
      await waitForText('Add planned payment');
      await tester.tap(find.text('Add planned payment'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Internet');
      await tester.enterText(find.byType(TextFormField).last, '7.00');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final addPayment = find.widgetWithText(FilledButton, 'Add');
      final paymentFormScroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        addPayment,
        250,
        scrollable: paymentFormScroll,
      );
      final checks = find
          .byType(CheckboxListTile)
          .evaluate()
          .map((element) => (element.widget as CheckboxListTile).title)
          .whereType<Text>()
          .map((label) => label.data)
          .toList();
      expect(checks.sublist(checks.length - 3), [
        'Record payment automatically',
        'Include in daily budget',
        'Notify when recorded in Snap',
      ]);
      await tester.ensureVisible(addPayment);
      await tester.pumpAndSettle();
      await tester.runAsync(() async => tester.tap(addPayment.hitTestable()));
      await waitFor(find.widgetWithText(ListTile, 'Internet'));
      await tester.runAsync(() async {
        final snapshot = await ledger.read();
        expect(snapshot!.payments.single.amountMinor, 700);
        expect(snapshot.payments.single.includeInBudget, true);
      });
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(10, 350), const Offset(320, 0));
      await tester.pumpAndSettle();
      await waitFor(find.text('Home').hitTestable());
      await tester.tap(find.text('Home'));
      await waitFor(find.textContaining('Reserved for payments: 7.00 EUR'));

      await tester.tap(find.text('More').last);
      await waitForText('Loans and debts');
      await tester.runAsync(
        () async => tester.tap(find.text('Loans and debts')),
      );
      await waitForText('Add loan or debt');
      await tester.runAsync(
        () async => tester.tap(find.text('Add loan or debt')),
      );
      await waitForText('Outstanding principal');
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Test loan');
      await tester.enterText(fields.at(2), '10.00');
      final saveDebt = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveDebt);
      await tester.runAsync(() async => tester.tap(saveDebt));
      final loanRow = find.widgetWithText(ListTile, 'Test loan');
      await waitFor(loanRow.hitTestable());
      await tester.tap(loanRow);
      await waitForText('Record repayment');
      await tester.tap(find.text('Record repayment'));
      await waitForText('Interest');
      await tester.enterText(fields.at(0), '2.00');
      await tester.enterText(fields.at(1), '0.50');
      await tester.runAsync(() async => tester.tap(saveDebt));
      await waitForText('8.00 EUR');

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await waitFor(find.text('14.00  EUR', findRichText: true));
      await waitFor(find.text('History').hitTestable());
      await tester.tap(find.text('History'));
      await waitFor(find.textContaining('Debt principal paid'));
      expect(find.textContaining('Debt principal paid'), findsOneWidget);
      await tester.tap(find.textContaining('Debt interest and fees paid'));
      await tester.pumpAndSettle();
      expect(find.text('Interest'), findsOneWidget);
      expect(find.text('0.50 EUR'), findsWidgets);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.runAsync(() async => tester.tap(find.text('Coffee')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'morning'), findsOneWidget);
      await tester.runAsync(
        () async => tester.tap(find.text('Change category')),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () async => tester.tap(find.text('Cafés and restaurants')),
      );
      await waitFor(find.textContaining('Expense · Cafés and restaurants'));

      await tester.tap(find.text('Home'));
      await waitFor(find.byKey(const ValueKey('quick-entry')).hitTestable());
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await tester.runAsync(() async => tester.tap(find.text('Analytics')));
      await waitForText('Cafés and restaurants');
      await tester.tap(find.text('Cafés and restaurants'));
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('3.50 EUR'), findsWidgets);
      expect(find.text('2.50 EUR'), findsNothing);
      // Review an existing operation, then repeat it only after confirmation.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.history));
      final coffee = find.widgetWithText(ListTile, 'Coffee');
      Future<void> waitForCopies(int count) async {
        for (
          var attempt = 0;
          attempt < 30 && coffee.evaluate().length != count;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(coffee, findsNWidgets(count));
      }

      await waitFor(coffee);
      await tester.ensureVisible(coffee);
      await tester.drag(coffee, const Offset(255, 0));
      await tester.pumpAndSettle();
      final repeat = find.widgetWithText(FilledButton, 'Repeat transaction');
      expect(repeat, findsOneWidget);
      await tester.runAsync(() async {
        expect(
          (await ledger.read())!.operations.where(
            (row) => row['note'] == 'Coffee',
          ),
          hasLength(1),
        );
      });
      await tester.ensureVisible(repeat);
      await tester.runAsync(() async => tester.tap(repeat));
      await waitForText('Transaction repeated');
      await waitForCopies(2);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.ensureVisible(coffee.first);
      await tester.drag(coffee.first, const Offset(-255, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete transaction'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () async =>
            tester.tap(find.widgetWithText(FilledButton, 'Delete transaction')),
      );
      await waitForText('Transaction deleted');
      await waitForCopies(1);
      final bulkAction = find.byTooltip(
        'Change categories for multiple transactions',
      );
      expect(bulkAction, findsNothing);
      ledger.bindPlusAccess(() => true);
      await tester.runAsync(() async => tester.tap(find.text('Undo')));
      await waitForCopies(2);
      await tester.ensureVisible(bulkAction);
      await tester.tap(bulkAction);
      await tester.pumpAndSettle();
      final choices = find.widgetWithText(CheckboxListTile, 'Coffee');
      await tester.tap(choices.first);
      await tester.pump();
      await tester.tap(choices.last);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Change category'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async => tester.tap(find.text('Groceries')));
      await waitFor(find.textContaining('Expense · Groceries'));
      expect(find.textContaining('Expense · Groceries'), findsNWidgets(2));
      await tester.ensureVisible(coffee.first);
      await tester.tap(coffee.first);
      await tester.pumpAndSettle();
      final schedule = find.text('Schedule as a recurring payment');
      await tester.ensureVisible(schedule);
      await tester.tap(schedule);
      await tester.pumpAndSettle();
      expect(find.text('New payment'), findsOneWidget);
      final paymentFields = find.byType(TextFormField);
      expect(
        tester.widget<TextFormField>(paymentFields.first).controller!.text,
        'Coffee',
      );
      expect(
        tester.widget<TextFormField>(paymentFields.at(1)).controller!.text,
        '3.50',
      );
      await tester.runAsync(() async {
        expect((await ledger.read())!.payments.single.name, 'Internet');
      });
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.ensureVisible(coffee.first);
      await tester.tap(coffee.first);
      await tester.pumpAndSettle();
      final refundAction = find.text('Record refund');
      await tester.scrollUntilVisible(
        refundAction.hitTestable(),
        120,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async => tester.tap(refundAction.hitTestable()));
      await waitFor(find.widgetWithText(FilledButton, 'Record refund'));
      final refundField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(refundField, '1.50');
      await tester.runAsync(
        () async =>
            tester.tap(find.widgetWithText(FilledButton, 'Record refund')),
      );
      final refund = find.widgetWithText(ListTile, 'Refund');
      await waitFor(refund);
      await tester.ensureVisible(refund);
      await tester.tap(refund);
      await tester.pumpAndSettle();
      expect(find.text('Saved on this device'), findsOneWidget);
      await tester.tap(find.text('Original purchase'));
      await tester.pumpAndSettle();
      expect(find.text('3.50 EUR'), findsWidgets);
      expect(find.text('Coffee'), findsWidgets);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      final sources = find.widgetWithText(ListTile, 'Income sources');
      await tester.ensureVisible(sources);
      await tester.runAsync(() async => tester.tap(sources));
      final addSource = find.widgetWithText(FilledButton, 'Add income source');
      await waitFor(addSource);
      await tester.tap(addSource);
      await tester.pumpAndSettle();
      final incomeFields = find.byType(TextFormField);
      await tester.enterText(incomeFields.first, 'Test salary');
      await tester.enterText(incomeFields.at(1), '125.00');
      final saveSource = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveSource);
      await tester.runAsync(() async => tester.tap(saveSource));
      await waitForText('Test salary');
      await tester.runAsync(() async {
        final data = (await ledger.read())!;
        expect(data.incomeSources.single.amountMinor, 12500);
        expect(
          data.operations.where((row) => row['income_source_id'] != null),
          isEmpty,
        );
      });
      final recordReceipt = find.widgetWithText(TextButton, 'Record receipt');
      await waitFor(recordReceipt);
      await tester.runAsync(() async => tester.tap(recordReceipt));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ),
        '120.00',
      );
      final confirmReceipt = find.widgetWithText(
        FilledButton,
        'Record receipt',
      );
      await tester.runAsync(() async => tester.tap(confirmReceipt));
      await tester.pumpAndSettle();
      final awaitingReceipt = find.textContaining(
        'Income awaiting confirmation',
      );
      for (
        var attempt = 0;
        attempt < 30 && awaitingReceipt.evaluate().isNotEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(awaitingReceipt, findsNothing);
      await tester.runAsync(() async {
        final data = (await ledger.read())!;
        final receipt = data.operations.singleWhere(
          (row) => row['income_source_id'] == data.incomeSources.single.id,
        );
        expect(receipt['amount_minor'], 12000);
      });
      expect(tester.takeException(), isNull);
    },
  );
}
