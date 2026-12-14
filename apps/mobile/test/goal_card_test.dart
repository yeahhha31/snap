import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/daily_budget.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/local_finances.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/theme.dart';

class _Ledger extends LocalLedger {
  _Ledger() : super(() async => throw UnsupportedError('Test only'));

  @override
  Future<LedgerSnapshot?> read() async => LedgerSnapshot(
    syncedAt: DateTime(2026),
    accounts: [
      {'id': 'cash', 'name': 'Cash', 'currency': 'EUR', 'balance_minor': 10000},
      {
        'id': 'goal',
        'name': 'Journey',
        'currency': 'EUR',
        'balance_minor': 100,
        'goal_target_minor': 10000,
      },
    ],
    operations: [],
  );
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'goal actions remain separated on a narrow screen in $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final ledger = _Ledger();
        addTearDown(ledger.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: snapTheme(brightness),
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
        final fund = find.widgetWithText(FilledButton, 'Fund goal');
        final automation = find.widgetWithText(
          OutlinedButton,
          'Automatic contributions',
        );
        final delete = find.widgetWithText(TextButton, 'Delete goal');
        expect(fund, findsOneWidget);
        expect(automation, findsOneWidget);
        expect(delete, findsOneWidget);
        expect(
          tester.getRect(fund).bottom,
          lessThan(tester.getRect(automation).top),
        );
        expect(
          tester.getRect(automation).bottom,
          lessThan(tester.getRect(delete).top),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
