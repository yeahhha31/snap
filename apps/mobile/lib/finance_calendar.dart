import 'debt_schedule.dart';
import 'goal_plan.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

enum CalendarEventKind {
  actual,
  income,
  payment,
  subscription,
  debt,
  trial,
  goal,
}

typedef CalendarEvent = ({
  DateTime day,
  CalendarEventKind kind,
  String? name,
  String? operationKind,
  String? currency,
  BigInt? amount,
});

List<CalendarEvent> financeCalendar(
  LedgerSnapshot snapshot,
  DateTime from,
  DateTime through,
) {
  final accounts = {for (final row in snapshot.accounts) row['id']: row};
  final results = <CalendarEvent>[];
  bool within(DateTime day) => !day.isBefore(from) && !day.isAfter(through);
  void planned(
    DateTime day,
    CalendarEventKind kind,
    String name,
    String accountId,
    BigInt? amount,
  ) {
    final account = accounts[accountId];
    if (account == null || account['archived'] == true || !within(day)) return;
    results.add((
      day: day,
      kind: kind,
      name: name,
      operationKind: null,
      currency: account['currency'] as String?,
      amount: amount,
    ));
  }

  for (final operation in snapshot.operations) {
    final local = DateTime.tryParse(operation['occurred_at'] as String? ?? '')
        ?.toLocal();
    if (local == null || !within(calendarDay(local))) continue;
    final kind = operation['kind'] as String;
    final value = BigInt.from(operation['amount_minor'] as int);
    results.add((
      day: calendarDay(local),
      kind: CalendarEventKind.actual,
      name:
          (operation['name'] ?? operation['note'] ?? operation['memo'])
              as String?,
      operationKind: kind,
      currency: accounts[operation['account_id']]?['currency'] as String?,
      amount: const {'expense', 'debt_out', 'debt_cost_out'}.contains(kind)
          ? -value
          : value,
    ));
  }
  for (final source in snapshot.incomeSources.where((item) => !item.archived)) {
    var due = source.due;
    while (due != null && !due.isAfter(through)) {
      planned(
        due,
        CalendarEventKind.income,
        source.name,
        source.accountId,
        BigInt.from(source.amountMinor),
      );
      final next = source.nextAfter(due);
      due = next != null && next.isAfter(due) ? next : null;
    }
  }
  for (final payment in snapshot.payments) {
    final kind = payment.subscription == null
        ? CalendarEventKind.payment
        : CalendarEventKind.subscription;
    for (final day in payment.datesInRange(from, through)) {
      planned(
        day,
        kind,
        payment.name,
        payment.accountId,
        -BigInt.from(payment.amountMinor),
      );
    }
    if (payment.subscription?.trialEnds case final DateTime trial
        when !payment.archived && !payment.paused) {
      planned(
        trial,
        CalendarEventKind.trial,
        payment.name,
        payment.accountId,
        null,
      );
    }
  }
  for (final debt in snapshot.debts.where(
    (item) => !item.archived && !item.isSettled,
  )) {
    final rows = debt.schedule.isNotEmpty
        ? debt.schedule
        : [
            if (debt.due case final date?)
              DebtInstallment(date, debt.duePrincipalMinor, debt.dueCostsMinor),
          ];
    for (final row in rows) {
      final value = BigInt.from(row.principal) + BigInt.from(row.costs);
      planned(
        row.date,
        CalendarEventKind.debt,
        debt.name,
        debt.accountId,
        debt.moneyLent ? value : -value,
      );
    }
  }
  for (final account in accounts.values) {
    if (account['goal_target_minor'] == null ||
        account['goal_paused'] == true) {
      continue;
    }
    if (goalDeadline(account['goal_deadline']) case final deadline?) {
      planned(
        deadline,
        CalendarEventKind.goal,
        account['name'] as String,
        account['id'] as String,
        null,
      );
    }
  }
  return results..sort((a, b) {
    final date = a.day.compareTo(b.day);
    return date != 0 ? date : a.kind.index.compareTo(b.kind.index);
  });
}
