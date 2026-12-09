import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_mobile/main.dart';

Future<SharedPreferences> openSnap(
  WidgetTester tester, {
  Map<String, Object> initial = const {},
}) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(SnapApp(preferences: prefs));
  await tester.pumpAndSettle();
  return prefs;
}

void main() {
  testWidgets('onboarding advances and keeps the welcome complete', (
    tester,
  ) async {
    final prefs = await openSnap(tester);
    expect(find.text('Your money. Your rules.'), findsOneWidget);

    for (final title in [
      'One tap. Done.',
      'Get closer to your goals.',
      'Take charge of your future.',
    ]) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    }

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(prefs.getBool('welcomed'), true);
    expect(find.text('Your finances'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(SnapApp(preferences: prefs));
    await tester.pumpAndSettle();
    expect(find.text('Your finances'), findsOneWidget);
  });

  testWidgets('history and quick add preserve the selected destination', (
    tester,
  ) async {
    await openSnap(tester, initial: {'welcomed': true});
    await tester.tap(find.byIcon(Icons.receipt_long_outlined).last);
    await tester.pumpAndSettle();
    expect(find.text('Activity'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_circle));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Quick entry will be available when accounts and transactions are enabled.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Activity'), findsOneWidget);
  });

  testWidgets('language and dark theme are applied and saved', (tester) async {
    final prefs = await openSnap(tester, initial: {'welcomed': true});
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(prefs.getString('appearance'), 'dark');
    expect(
      Theme.of(tester.element(find.byType(Scaffold))).brightness,
      Brightness.dark,
    );

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Беларуская'));
    await tester.pumpAndSettle();
    expect(prefs.getString('language'), 'be');
    expect(find.text('Налады'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
