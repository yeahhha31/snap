import 'offline_journal.dart';

class GoalAutomation {
  const GoalAutomation({
    required this.sourceId,
    this.enabled = false,
    this.incomeBasisPoints = 0,
    this.salaryMinor = 0,
    this.roundUpMinor = 0,
    this.dailyLeftover = false,
    this.beforeSalary = false,
    this.protectedMinor = 0,
  });

  static GoalAutomation? fromAccount(JournalEntry goal) {
    final row = goal['goal_automation'];
    if (row is! JournalEntry) return null;
    return GoalAutomation(
      sourceId: row['source_id'] as String,
      enabled: row['enabled'] == true,
      incomeBasisPoints: row['income_bps'] as int? ?? 0,
      salaryMinor: row['salary_minor'] as int? ?? 0,
      roundUpMinor: row['round_up_minor'] as int? ?? 0,
      dailyLeftover: row['daily_leftover'] == true,
      beforeSalary: row['before_salary'] == true,
      protectedMinor: row['protected_minor'] as int? ?? 0,
    );
  }

  final String sourceId;
  final bool enabled;
  final int incomeBasisPoints;
  final int salaryMinor;
  final int roundUpMinor;
  final bool dailyLeftover;
  final bool beforeSalary;
  final int protectedMinor;

  bool get hasMethod =>
      incomeBasisPoints > 0 ||
      salaryMinor > 0 ||
      roundUpMinor > 0 ||
      dailyLeftover ||
      beforeSalary;

  JournalEntry toJson() => {
    'source_id': sourceId,
    'enabled': enabled,
    'income_bps': incomeBasisPoints,
    'salary_minor': salaryMinor,
    'round_up_minor': roundUpMinor,
    'daily_leftover': dailyLeftover,
    'before_salary': beforeSalary,
    'protected_minor': protectedMinor,
  };
}
