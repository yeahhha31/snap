import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/main.dart';
import 'package:snap_mobile/offline_journal.dart';

class _EmptyLedger extends LocalLedger {
  _EmptyLedger() : super(() => throw StateError('Test uses an empty ledger'));

  @override
  Future<LedgerSnapshot?> read() async => null;
}

void main() {
  testWidgets('outer navigation tabs keep hover and press inside the panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 930);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({
      'welcomed': true,
      'language': 'en',
      'appearance': 'dark',
    });
    final ledger = _EmptyLedger();
    addTearDown(ledger.dispose);
    final prefs = await SharedPreferences.getInstance();
    const frameKey = ValueKey('frame');
    await tester.pumpWidget(
      RepaintBoundary(
        key: frameKey,
        child: SnapApp(preferences: prefs, ledger: ledger),
      ),
    );
    await tester.pumpAndSettle();
    final frame = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frameKey),
    );
    final quickEntry = find.byKey(const ValueKey('quick-entry'));
    final plus = find.descendant(
      of: quickEntry,
      matching: find.byIcon(Icons.add),
    );
    expect(find.text('Quick add'), findsNothing);
    expect(find.byTooltip('Quick add'), findsNothing);
    final panel = find.ancestor(
      of: quickEntry,
      matching: find.byType(ClipRRect),
    );
    final bounds = tester.getRect(panel);
    expect(bounds.bottom, 930);

    Future<(int, int)> sample(Offset outer, Offset inner) async {
      final image = frame.toImageSync();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int pixel(Offset p) =>
            bytes.getUint32((p.dy.round() * image.width + p.dx.round()) * 4);
        return (pixel(outer), pixel(inner));
      } finally {
        image.dispose();
      }
    }

    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(2, 2));
    for (final (label, edge, side) in [
      ('Home', bounds.left, 1),
      ('More', bounds.right, -1),
    ]) {
      final outer = Offset(edge + side * 4, bounds.top + 4);
      final inner = Offset(edge + side * 22, bounds.top + 26);
      final tab = tester.getCenter(find.text(label).last);
      final idle = await tester.runAsync(() => sample(outer, inner));
      await mouse.moveTo(tab);
      await tester.pumpAndSettle();
      final hover = (await tester.runAsync(() => sample(outer, inner)))!;
      expect(hover.$1, idle!.$1);
      expect(hover.$2, isNot(idle.$2));
      await mouse.moveTo(const Offset(2, 2));
      await tester.pumpAndSettle();

      final touch = await tester.startGesture(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final pressed = (await tester.runAsync(() => sample(outer, inner)))!;
      expect(pressed.$1, idle.$1);
      expect(pressed.$2, isNot(idle.$2));
      await touch.cancel();
      await tester.pumpAndSettle();
    }
    await mouse.removePointer();

    final tabIcons = find.descendant(
      of: panel,
      matching: find.byType(AnimatedScale),
    );
    List<double> scales() => tester
        .widgetList<AnimatedScale>(tabIcons)
        .map((icon) => icon.scale)
        .toList();
    expect(scales(), [1.16, 1, 1, 1]);
    for (final icon in tabIcons.evaluate()) {
      expect(
        tester.getSize(find.byElementPredicate((e) => e == icon)),
        const Size.square(24),
      );
    }
    final bank = find.byIcon(Icons.account_balance_outlined);
    expect(
      tester.widget<Icon>(bank).size,
      lessThan(tester.widget<Icon>(find.byIcon(Icons.history)).size!),
    );
    final plusSize = tester.getSize(plus);
    await tester.tap(find.text('Capital').last);
    await tester.pumpAndSettle();
    expect(scales(), [1, 1, 1.16, 1]);
    expect(tester.getRect(panel).bottom, 922);
    expect(tester.getSize(plus), plusSize);
    await tester.tap(find.text('History').last);
    await tester.pumpAndSettle();
    expect(scales(), [1, 1.16, 1, 1]);
    await tester.dragFrom(const Offset(120, 400), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(scales(), [1, 1.16, 1, 1]);
    await tester.dragFrom(const Offset(10, 400), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(scales(), [1.16, 1, 1, 1]);
    for (final (label, activeIcon) in [('Capital', 2), ('More', 3)]) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(scales()[activeIcon], 1.16);
      await tester.dragFrom(const Offset(10, 400), const Offset(160, 0));
      await tester.pumpAndSettle();
      expect(scales(), [1.16, 1, 1, 1]);
    }
  });
}
