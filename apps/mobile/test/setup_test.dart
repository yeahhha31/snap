import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/setup_page.dart';

class _SetupClient extends AuthClient {
  _SetupClient() : super(Uri.parse('https://snap.example.test'));
  final updates = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> saveSetup(Map<String, dynamic> draft) async {
    updates.add(Map.of(draft));
    return draft;
  }
}

void main() {
  testWidgets(
    'optional setup steps save entered details and let the user resume',
    (tester) async {
      final client = _SetupClient();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: SetupPage(client: client, draft: {'step': 1}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('name')), 'Snap Tester');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Next'));
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(client.updates.single, {'step': 2, 'name': 'Snap Tester'});
      expect(find.text('Currencies'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('reporting_currency')),
        'eur',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save for later'));
      await tester.tap(find.text('Save for later'));
      await tester.pumpAndSettle();
      expect(client.updates.last, {
        'step': 2,
        'name': 'Snap Tester',
        'reporting_currency': 'EUR',
      });
    },
  );
}
