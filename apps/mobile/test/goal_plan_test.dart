import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/goal_artwork.dart';
import 'package:snap_mobile/goal_plan.dart';

void main() {
  test('goal milestone thresholds use exact minor units', () {
    expect(
      [
        0,
        249,
        250,
        499,
        500,
        749,
        750,
        899,
        900,
        999,
        1000,
        1200,
      ].map((saved) => reachedGoalMilestone(saved, 1000)),
      [0, 0, 25, 25, 50, 50, 75, 75, 90, 90, 100, 100],
    );
    expect(reachedGoalMilestone(1, 3), 25);
    expect(reachedGoalMilestone(2, 0), 0);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('each goal model ships both progress images', () async {
    for (final model in GoalModel.values) {
      expect(GoalModel.fromId(model.id), model);
      for (final suffix in ['', '-covered']) {
        final image = await rootBundle.load(
          'assets/goals/${model.id}$suffix.jpg',
        );
        expect(image.lengthInBytes, greaterThan(0));
      }
    }
  });

  test('goal contribution rounds up toward the chosen date', () {
    final today = DateTime.utc(2028, 2, 28);
    final deadline = DateTime.utc(2028, 3, 1);
    expect(goalContribution(100, 203, deadline, today), (
      daily: BigInt.from(35),
      monthly: BigInt.from(52),
    ));
    expect(goalContribution(100, 203, today, today)?.daily, BigInt.from(103));
    expect(
      goalContribution(100, 203, DateTime.utc(2028, 2, 27), today),
      isNull,
    );
    expect(goalContribution(203, 203, deadline, today), isNull);
  });
}
