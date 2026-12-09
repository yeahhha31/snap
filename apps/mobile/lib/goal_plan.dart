import 'planned_payment.dart';

enum GoalPriority { high, normal, low }

GoalPriority goalPriority(Object? value) =>
    GoalPriority.values.where((item) => item.name == value).firstOrNull ??
    GoalPriority.normal;

DateTime? goalDeadline(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

({BigInt daily, BigInt monthly})? goalContribution(
  int saved,
  int target,
  DateTime? deadline,
  DateTime now,
) {
  final today = calendarDay(now);
  if (deadline == null || deadline.isBefore(today) || saved >= target) {
    return null;
  }
  final days = BigInt.from(deadline.difference(today).inDays + 1);
  final months = BigInt.from(
    (deadline.year - today.year) * 12 + deadline.month - today.month + 1,
  );
  final remaining = BigInt.from(target) - BigInt.from(saved);
  BigInt roundedUp(BigInt divisor) =>
      (remaining + divisor - BigInt.one) ~/ divisor;
  return (daily: roundedUp(days), monthly: roundedUp(months));
}

const goalMilestones = [25, 50, 75, 90, 100];

int reachedGoalMilestone(int saved, int target) {
  if (target <= 0) return 0;
  final funded = BigInt.from(saved) * BigInt.from(100);
  final planned = BigInt.from(target);
  return goalMilestones.reversed.firstWhere(
    (percent) => funded >= planned * BigInt.from(percent),
    orElse: () => 0,
  );
}
