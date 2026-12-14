import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/keyboard_dismiss.dart';

void main() {
  testWidgets('empty space dismisses keyboard without consuming controls', (
    tester,
  ) async {
    var presses = 0;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => KeyboardDismiss(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              TextField(controller: controller),
              ElevatedButton(
                onPressed: () => presses++,
                child: const Text('Go'),
              ),
              const Expanded(child: SizedBox.expand()),
            ],
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '42');
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tapAt(const Offset(20, 500));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(controller.text, '42');

    await tester.tap(find.text('Go'));
    expect(presses, 1);
  });
}
