import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/goal_artwork.dart';

void main() {
  test(
    'goal progress clamps to the part of the artwork that can be revealed',
    () {
      expect(goalRevealFraction(-10, 100), 0);
      expect(goalRevealFraction(0, 100), 0);
      expect(goalRevealFraction(65, 100), .65);
      expect(goalRevealFraction(125, 100), 1);
      expect(goalRevealFraction(65, 0), 0);
    },
  );

  test('old goals and unavailable model IDs can still load', () {
    expect(GoalModel.fromId(null), isNull);
    expect(GoalModel.fromId('future-model'), isNull);
    expect(GoalModel.fromId('porsche-911-gt3-rs'), GoalModel.porsche);
  });
}
