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

/// Monthly estimate with a calendar anchor and half-up minor-unit rounding.
/// Each rate change applies from its one-based installment number.
List<DebtInstallment> calculateDebtSchedule({
  required int principal,
  required int annualBasisPoints,
  required int months,
  required DateTime firstDue,
  required LoanMethod method,
  Map<int, int> rateChanges = const {},
}) {
  bool invalidRate(int rate) => rate < 0 || rate > 100000;
  if (principal < months ||
      principal > 1000000000000000 ||
      months < 1 ||
      months > 600 ||
      invalidRate(annualBasisPoints) ||
      rateChanges.entries.any(
        (change) =>
            change.key < 2 || change.key > months || invalidRate(change.value),
      )) {
    throw ArgumentError('Invalid loan terms');
  }
  final denominator = BigInt.from(120000);
  BigInt rounded(BigInt n, BigInt d) =>
      (n * BigInt.two + d) ~/ (d * BigInt.two);
  BigInt annuity(int amount, BigInt rate, int terms) {
    final balance = BigInt.from(amount);
    if (rate == BigInt.zero) return rounded(balance, BigInt.from(terms));
    final factor = (denominator + rate).pow(terms);
    return rounded(
      balance * rate * factor,
      denominator * (factor - denominator.pow(terms)),
    );
  }

  var rate = BigInt.from(annualBasisPoints);
  var installment = method == LoanMethod.annuity
      ? annuity(principal, rate, months)
      : BigInt.zero;
  var remaining = principal;

  return [
    for (var index = 0; index < months && remaining > 0; index++)
      (() {
        if (rateChanges[index + 1] case final next?) {
          rate = BigInt.from(next);
          if (method == LoanMethod.annuity) {
            installment = annuity(remaining, rate, months - index);
          }
        }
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

/// A partial plan does not establish a payoff date.
DateTime? scheduledPayoff(Iterable<DebtInstallment> schedule, int principal) {
  var remaining = BigInt.from(principal);
  DateTime? last;
  for (final item in schedule) {
    remaining -= BigInt.from(item.principal);
    last = item.date;
  }
  return remaining == BigInt.zero ? last : null;
}

/// Moves the saved terms by the same number of days. Enter any lender
/// changes to principal or costs as edits to the shifted installments.
List<DebtInstallment> deferDebtSchedule(
  List<DebtInstallment> schedule,
  DateTime firstDue,
) {
  if (schedule.isEmpty || !firstDue.isAfter(schedule.first.date)) {
    throw ArgumentError('Invalid deferral');
  }
  final shift = firstDue.difference(schedule.first.date);
  return [
    for (final item in schedule)
      DebtInstallment(item.date.add(shift), item.principal, item.costs),
  ];
}
