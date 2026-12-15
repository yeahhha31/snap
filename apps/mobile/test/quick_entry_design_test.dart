import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/daily_budget.dart';
import 'package:snap_mobile/finance_page.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/local_finances.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/theme.dart';

class _QuickEntryLedger extends LocalLedger {
  _QuickEntryLedger() : super(() async => throw UnsupportedError('Test only'));
  bool laptopArchived = false;
  JournalEntry? recorded;

  @override
  Future<void> record(JournalEntry entry) async => recorded = entry;

  @override
  Future<void> updateAccount(String id, JournalEntry settings) async {
    if (id != 'card') throw ArgumentError.value(id);
    laptopArchived = settings['archived'] as bool;
    notifyListeners();
  }

  @override
  Future<LedgerSnapshot?> read() async => LedgerSnapshot(
    syncedAt: DateTime(2026, 12, 9),
    accounts: [
      {'id': 'cash', 'name': 'Cash', 'currency': 'EUR'},
      {
        'id': 'card',
        'name': 'Laptop',
        'currency': 'EUR',
        'balance_minor': 10000,
        'goal_target_minor': 30000,
        'archived': laptopArchived,
      },
      {'id': 'usd', 'name': 'USD', 'currency': 'USD'},
    ],
    operations: [],
  );
}

void main() {
  testWidgets('quick entry keeps effects inside the round arrow buttons', (
    tester,
  ) async {
    final ledger = _QuickEntryLedger();
    addTearDown(ledger.dispose);
    final theme = snapTheme(Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openLocalQuickAdd(context, ledger),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final circles = find.byWidgetPredicate(
      (widget) =>
          widget is Material &&
          widget.shape is CircleBorder &&
          widget.clipBehavior == Clip.antiAlias,
    );
    expect(circles, findsNWidgets(2));
    expect(find.text('Quick add'), findsOneWidget);
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('100.00 EUR'), findsOneWidget);
    expect(find.text('Left to save'), findsOneWidget);
    expect(find.text('200.00 EUR'), findsOneWidget);
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Expense'), findsOneWidget);
    expect(find.text(r'$nap'), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.text('Transfer'), findsNothing);
    expect(find.text('Currency exchange'), findsNothing);
    expect(find.text('Add loan or debt'), findsNothing);
    expect(find.byTooltip('Income'), findsNothing);
    expect(find.byTooltip('Expense'), findsNothing);
    final arrow = find.widgetWithIcon(IconButton, Icons.north_east);
    expect(tester.widget<IconButton>(arrow).color, theme.colorScheme.onSurface);
    expect(tester.getSize(arrow), const Size.square(68));
    expect(
      tester.getRect(find.text('Expense')).top,
      greaterThan(tester.getRect(arrow).bottom),
    );
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byType(BottomSheet));
    await tester.flingFrom(
      sheet.topCenter + const Offset(0, 16),
      const Offset(0, 180),
      1100,
    );
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    for (final kind in ['Expense', 'Income']) {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kind));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Amount'), findsOneWidget);
      final note = find.widgetWithText(TextFormField, 'Note');
      expect(note, findsOneWidget);
      expect(find.text('Entry'), findsOneWidget);
      expect(find.text('Quick add'), findsNothing);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.getRect(note).bottom, lessThan(tester.getRect(save).top));
      expect(find.text('Category'), findsNothing);
      expect(find.text('Title'), findsNothing);
      expect(find.text('Tags (comma-separated)'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final addGoal = find.widgetWithText(ListTile, 'Add goal');
    await tester.ensureVisible(addGoal);
    await tester.tap(addGoal);
    await tester.pumpAndSettle();
    expect(
      tester.widget<FinanceEditor>(find.byType(FinanceEditor)).goal,
      isTrue,
    );
  });

  testWidgets('Capital opens transfers and currency exchange', (tester) async {
    final ledger = _QuickEntryLedger();
    addTearDown(ledger.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: LocalFinances(
            ledger: ledger,
            section: LocalSection.goals,
            onHistory: () {},
            onPreferences: () {},
            onGoals: () {},
            hideAmounts: false,
            onToggleAmounts: () {},
            dailyBudget: const DailyBudgetSettings(),
            onDailyBudgetChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (label, kind) in [
      ('Transfer', 'transfer'),
      ('Currency exchange', 'exchange'),
    ]) {
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
      final editor = find.byType(FinanceEditor);
      expect(tester.widget<FinanceEditor>(editor).initialKind, kind);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    final fund = find.text('Fund goal');
    await tester.ensureVisible(fund);
    await tester.tap(fund);
    await tester.pumpAndSettle();
    expect(find.text('Fund goal'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'To goal · EUR'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Note'), findsOneWidget);
    expect(find.text('Title'), findsNothing);
    expect(find.text('Tags (comma-separated)'), findsNothing);
    expect(find.text('Amount received'), findsNothing);
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.text('100.00 EUR'), findsOneWidget);
    expect(find.text('200.00 EUR'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final archive = find.widgetWithText(TextButton, 'Archive goal');
    await tester.ensureVisible(archive);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Archive goal'));
    await tester.pumpAndSettle();
    expect(ledger.laptopArchived, isTrue);
    expect(find.text('Laptop'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Archived'));
    await tester.pumpAndSettle();
    final restore = find.widgetWithText(OutlinedButton, 'Restore goal');
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(ledger.laptopArchived, isFalse);
    expect(find.text('Laptop'), findsOneWidget);
  });

  testWidgets('a fixed goal accepts an explicitly priced currency exchange', (
    tester,
  ) async {
    final ledger = _QuickEntryLedger();
    addTearDown(ledger.dispose);
    final bank = {'id': 'bank', 'name': 'Bank', 'currency': 'EUR'};
    final goal = {
      'id': 'goal',
      'name': 'Laptop',
      'currency': 'BYN',
      'balance_minor': 10000,
      'goal_target_minor': 30000,
    };
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: FinanceEditor(
          createAccount: ledger.createAccount,
          updateAccount: ledger.updateAccount,
          record: ledger.record,
          accounts: [bank, goal],
          account: false,
          initialKind: 'exchange',
          initialDestination: 'goal',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bank · EUR'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'From account · EUR'),
      '10',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'To goal · BYN'),
      '35',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(ledger.recorded, containsPair('account_id', 'bank'));
    expect(ledger.recorded, containsPair('destination_id', 'goal'));
    expect(ledger.recorded, containsPair('amount_minor', 1000));
    expect(ledger.recorded, containsPair('destination_amount_minor', 3500));
  });

  test('modal surfaces share the app palette in both themes', () {
    for (final brightness in Brightness.values) {
      final theme = snapTheme(brightness);
      final surface = theme.colorScheme.surface;
      expect(theme.dialogTheme.backgroundColor, surface);
      expect(theme.bottomSheetTheme.modalBackgroundColor, surface);
      expect(theme.datePickerTheme.backgroundColor, surface);
      expect(theme.datePickerTheme.rangePickerBackgroundColor, surface);
      expect(theme.timePickerTheme.backgroundColor, surface);
      expect(theme.popupMenuTheme.color, surface);
    }
  });
}
