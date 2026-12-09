import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/main.dart';
import 'package:snap_mobile/offline_journal.dart';

/// Provides a deterministic journal for navigation and form assertions. The
/// ledger's SQLite writes and balance updates have their own integration tests.
class _TestLedger extends LocalLedger {
  _TestLedger()
    : super(() async => throw UnsupportedError('Use the test snapshot'));

  LedgerSnapshot _snapshot = LedgerSnapshot(
    accounts: [],
    operations: [],
    syncedAt: DateTime.now(),
  );

  @override
  Future<LedgerSnapshot?> read() async => _snapshot;

  @override
  Future<void> createAccount(JournalEntry entry) async {
    _snapshot = _snapshot.updated(
      accounts: [
        ..._snapshot.accounts,
        {...entry, 'balance_minor': entry['opening_minor']},
      ],
    );
    notifyListeners();
  }

  @override
  Future<void> record(JournalEntry entry) async {
    _snapshot = _snapshot.updated(operations: [entry, ..._snapshot.operations]);
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'empty sections expose working account, transaction and goal actions',
    (tester) async {
      tester.view.physicalSize = const Size(430, 930);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'welcomed': true,
        'language': 'en',
      });
      final ledger = _TestLedger();
      addTearDown(ledger.dispose);
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        SnapApp(preferences: preferences, ledger: ledger),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Your first account'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'All'));
      await tester.pumpAndSettle();
      expect(find.text('Your first transaction'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add account'), findsOneWidget);

      await tester.tap(find.text('Savings').last);
      await tester.pumpAndSettle();
      expect(find.text('Your first savings goal'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add goal'), findsOneWidget);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      final plus = tester.getRect(find.widgetWithText(ListTile, 'Snap Plus'));
      final analytics = tester.getRect(
        find.widgetWithText(ListTile, 'Analytics'),
      );
      final debts = tester.getRect(
        find.widgetWithText(ListTile, 'Loans and debts'),
      );
      expect(analytics.top - plus.bottom, 12);
      expect(debts.top - analytics.bottom, 12);
      await tester.tap(find.text('Analytics'));
      await tester.pumpAndSettle();
      expect(find.text('Your first account'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Add account'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'Test cash');
      await tester.enterText(find.byType(TextFormField).at(1), 'EUR');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Your first transaction'), findsOneWidget);
      expect(find.text('Record income'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Record an expense'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '3.50');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Your first transaction'), findsNothing);
      expect(find.text('3.50 EUR'), findsWidgets);
      expect((await ledger.read())!.operations.single['amount_minor'], 350);
      expect(tester.takeException(), isNull);
    },
  );
}
