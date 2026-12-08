import 'dart:math' as math;

enum LoanMethod { annuity, differentiated }

class DebtInstallment {
  const DebtInstallment(this.date, this.principal, this.costs);

  factory DebtInstallment.fromJson(Map<String, dynamic> json) =>
      DebtInstallment(
        DateTime.parse(json['date'] as String),
        json['principal'] as int,
        json['costs'] as int,
      );

  final DateTime date;
  final int principal;
  final int costs;

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'principal': principal,
    'costs': costs,
  };
}

/// Fixed-rate monthly estimate with a calendar anchor and half-up minor-unit
/// rounding. Actual contract interest can instead be entered as a manual plan.
List<DebtInstallment> calculateDebtSchedule({
  required int principal,
  required int annualBasisPoints,
  required int months,
  required DateTime firstDue,
  required LoanMethod method,
}) {
  if (principal < months ||
      principal > 1000000000000000 ||
      months < 1 ||
      months > 600 ||
      annualBasisPoints < 0 ||
      annualBasisPoints > 100000) {
    throw ArgumentError('Invalid loan terms');
  }
  final denominator = BigInt.from(120000);
  final rate = BigInt.from(annualBasisPoints);
  BigInt rounded(BigInt n, BigInt d) =>
      (n * BigInt.two + d) ~/ (d * BigInt.two);
  final balance = BigInt.from(principal);
  final factor = (denominator + rate).pow(months);
  final installment = rate == BigInt.zero
      ? rounded(balance, BigInt.from(months))
      : rounded(
          balance * rate * factor,
          denominator * (factor - denominator.pow(months)),
        );
  var remaining = principal;

  return [
    for (var index = 0; index < months && remaining > 0; index++)
      (() {
        final interest = rounded(BigInt.from(remaining) * rate, denominator);
        final projected = switch (method) {
          LoanMethod.annuity => math.max(1, (installment - interest).toInt()),
          LoanMethod.differentiated =>
            principal ~/ months + (index < principal % months ? 1 : 0),
        };
        final part = index == months - 1
            ? remaining
            : math.min(projected, remaining);
        remaining -= part;
        final month = DateTime.utc(firstDue.year, firstDue.month + index);
        final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
        return DebtInstallment(
          DateTime.utc(
            month.year,
            month.month,
            math.min(firstDue.day, lastDay),
          ),
          part,
          interest.toInt(),
        );
      })(),
  ];
}

List<DebtInstallment> applyDebtPayment(
  List<DebtInstallment> schedule,
  int principal,
  int costs,
) {
  final remaining = <DebtInstallment>[];
  for (final item in schedule) {
    final part = math.min(item.principal, principal);
    final paid = math.min(item.costs, costs);
    principal -= part;
    costs -= paid;
    if (item.principal != part || item.costs != paid) {
      remaining.add(
        DebtInstallment(item.date, item.principal - part, item.costs - paid),
      );
    }
  }
  return remaining;
}
