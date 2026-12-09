import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_payouts.dart' show businessDate;
import 'package:snap_mobile/snap_business_schedule.dart';
import 'package:snap_mobile/theme.dart';

void main() {
  testWidgets('a due schedule can be recorded and advances to the next date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var due = '2020-01-31';
    final decisions = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/scheduled/fixture/occurrence') {
        decisions.add(payload!);
        due = '2090-02-28';
        return {'entry_id': 'synthetic-entry'};
      }
      expect(
        path,
        'business/scheduled?offset=0&reminders_on=${businessDate(DateTime.now())}',
      );
      return {
        'items': [
          {
            'id': 'fixture',
            'description': 'Synthetic servers',
            'currency': 'EUR',
            'amount_minor': 3000,
            'cadence': 'monthly',
            'expense_category': 'servers',
            'next_on': due,
            'automatic': false,
            'archived': false,
            'paused': false,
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
        home: SnapBusinessSchedule(
          request: request,
          onBack: () {},
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic servers'));
    await tester.pumpAndSettle();
    expect(find.text('Due'), findsOneWidget);
    expect(find.text('Servers'), findsOneWidget);
    await tester.tap(find.text('Record expense'));
    await tester.pumpAndSettle();

    expect(decisions.single, {
      'today': businessDate(DateTime.now()),
      'due_on': '2020-01-31',
      'action': 'record',
    });
    expect(find.text('Record expense'), findsNothing);
    expect(find.text('Due'), findsNothing);
  });
}
