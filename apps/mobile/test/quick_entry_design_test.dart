import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/local_finances.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/theme.dart';

class _QuickEntryLedger extends LocalLedger {
  _QuickEntryLedger() : super(() async => throw UnsupportedError('Test only'));

  @override
  Future<LedgerSnapshot?> read() async => LedgerSnapshot(
    syncedAt: DateTime(2026, 12, 9),
    accounts: [
      {'id': 'cash', 'name': 'Cash', 'currency': 'EUR'},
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
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Expense'), findsOneWidget);
    expect(find.byTooltip('Income'), findsNothing);
    expect(find.byTooltip('Expense'), findsNothing);
    final arrow = find.widgetWithIcon(IconButton, Icons.north_east);
    expect(tester.widget<IconButton>(arrow).color, theme.colorScheme.onSurface);
    expect(tester.getSize(arrow), const Size.square(68));
    expect(
      tester.getRect(find.text('Expense')).top,
      greaterThan(tester.getRect(arrow).bottom),
    );
    await tester.tap(find.text('Expense'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Amount'), findsOneWidget);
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
