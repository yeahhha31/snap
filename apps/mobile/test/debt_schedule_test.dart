import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/debt_schedule.dart';

void main() {
  test('fixed-rate annuity rounds each period and preserves principal', () {
    final rows = calculateDebtSchedule(
      principal: 120000,
      annualBasisPoints: 1200,
      months: 12,
      firstDue: DateTime.utc(2028, 1, 31),
      method: LoanMethod.annuity,
    );
    expect(rows.length, 12);
    expect(rows[0].principal, 9462);
    expect(rows[0].costs, 1200);
    expect(rows[1].date, DateTime.utc(2028, 2, 29));
    expect(rows[2].date, DateTime.utc(2028, 3, 31));
    expect(rows.fold(0, (total, row) => total + row.principal), 120000);
  });

  test('differentiated installments distribute rounding and accept a partial payment', () {
    final rows = calculateDebtSchedule(
      principal: 10001,
      annualBasisPoints: 1200,
      months: 3,
      firstDue: DateTime.utc(2028, 1, 31),
      method: LoanMethod.differentiated,
    );
    expect(rows.map((row) => row.principal), [3334, 3334, 3333]);
    expect(rows.map((row) => row.costs), [100, 67, 33]);
    final remaining = applyDebtPayment(rows, 4000, 100);
    expect(remaining.map((row) => row.principal), [2668, 3333]);
    expect(remaining.map((row) => row.costs), [67, 33]);
  });

  test('zero-rate annuity has no interest and closes residual principal', () {
    final rows = calculateDebtSchedule(
      principal: 100,
      annualBasisPoints: 0,
      months: 3,
      firstDue: DateTime.utc(2026, 12, 31),
      method: LoanMethod.annuity,
    );
    expect(rows.map((row) => row.principal), [33, 33, 34]);
    expect(rows.map((row) => row.costs), [0, 0, 0]);
  });

  test(
    'variable rates apply from the chosen payment and preserve principal',
    () {
      final schedule = calculateDebtSchedule(
        principal: 120000,
        annualBasisPoints: 0,
        months: 3,
        firstDue: DateTime.utc(2028, 1, 31),
        method: LoanMethod.differentiated,
        rateChanges: {2: 1200, 3: 2400},
      );
      expect(schedule.map((row) => row.principal), [40000, 40000, 40000]);
      expect(schedule.map((row) => row.costs), [0, 800, 800]);
      expect(schedule[1].date, DateTime.utc(2028, 2, 29));
      expect(scheduledPayoff(schedule, 120000), DateTime.utc(2028, 3, 31));
      expect(scheduledPayoff(schedule.take(2), 120000), isNull);

      final annuity = calculateDebtSchedule(
        principal: 120000,
        annualBasisPoints: 0,
        months: 3,
        firstDue: DateTime.utc(2028, 1, 31),
        method: LoanMethod.annuity,
        rateChanges: {2: 1200},
      );
      expect(annuity.map((row) => row.costs), [0, 800, 402]);
      expect(annuity.fold(0, (total, row) => total + row.principal), 120000);
      expect(
        (annuity[1].principal +
                annuity[1].costs -
                annuity[2].principal -
                annuity[2].costs)
            .abs(),
        lessThanOrEqualTo(1),
      );
    },
  );

  test('payment holiday shifts the schedule and keeps the entered amounts', () {
    final original = [
      DebtInstallment(DateTime.utc(2028, 2, 29), 610, 90),
      DebtInstallment(DateTime.utc(2028, 3, 31), 390, 40),
    ];
    final deferred = deferDebtSchedule(original, DateTime.utc(2028, 3, 2));
    expect(deferred.map((item) => item.date), [
      DateTime.utc(2028, 3, 2),
      DateTime.utc(2028, 4, 2),
    ]);
    expect(deferred.map((item) => (item.principal, item.costs)), [
      (610, 90),
      (390, 40),
    ]);
    expect(scheduledPayoff(deferred, 1000), DateTime.utc(2028, 4, 2));
  });
}
