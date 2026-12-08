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
        await tester.pumpAndSettle();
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
      await tester.tap(find.widgetWithText(OutlinedButton, 'Add account'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Cash');
      await tester.enterText(find.byType(TextFormField).at(1), 'EUR');
      await tester.enterText(find.byType(TextFormField).at(2), '20.00');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      });
      await waitForText('20.00 EUR');

      await tester.runAsync(() async {
        await tester.tap(find.byIcon(Icons.add_circle));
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
      await waitForText('16.50 EUR');
      await tester.tap(find.byIcon(Icons.receipt_long_outlined).last);
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('−3.50 EUR'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Planned payments'));
      });
      await waitForText('Add planned payment');
      await tester.tap(find.text('Add planned payment'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Internet');
      await tester.enterText(find.byType(TextFormField).last, '7.00');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      });
      await waitForText('Internet');
      await tester.runAsync(() async {
        final snapshot = await ledger.read();
        expect(snapshot!.payments.single.amountMinor, 700);
        expect(snapshot.payments.single.includeInBudget, true);
      });
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await waitFor(find.textContaining('Reserved for payments: 7.00 EUR'));

      await tester.runAsync(() async {
        await tester.tap(find.byIcon(Icons.add_circle));
      });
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
      await waitForText('Loans and debts');
      await tester.runAsync(
        () async => tester.tap(find.text('Loans and debts')),
      );
      await waitForText('Test loan');
      await tester.tap(find.text('Test loan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record repayment'));
      await waitForText('Interest');
      await tester.enterText(fields.at(0), '2.00');
      await tester.enterText(fields.at(1), '0.50');
      await tester.runAsync(() async => tester.tap(saveDebt));
      await waitForText('8.00 EUR');

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await waitForText('14.00 EUR');
      await tester.tap(find.byIcon(Icons.receipt_long_outlined).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Debt principal paid'), findsOneWidget);
      expect(find.textContaining('Interest: 0.50 EUR'), findsOneWidget);
      await tester.runAsync(() async => tester.tap(find.text('Coffee')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () async => tester.tap(find.text('Cafés and restaurants')),
      );
      await waitFor(find.textContaining('Expense · Cafés and restaurants'));

      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Analytics'));
      await tester.runAsync(
        () async => tester.tap(find.widgetWithText(TextButton, 'Analytics')),
      );
      await waitForText('Cafés and restaurants');
      await tester.tap(find.text('Cafés and restaurants'));
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('3.50 EUR'), findsWidgets);
      expect(find.text('2.50 EUR'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
