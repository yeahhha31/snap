import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/daily_budget.dart';
import 'package:snap_mobile/income_source.dart';
import 'package:snap_mobile/planned_payment.dart';

void main() {
  test(
    'income dates bound obligations per currency without adding expected cash',
    () {
      final today = DateTime.utc(2027, 1, 25);
      final accounts = [
        {
          'id': 'eur',
          'currency': 'EUR',
          'balance_minor': 9500,
          'include_in_budget': true,
        },
        {
          'id': 'usd',
          'currency': 'USD',
          'balance_minor': 1400,
          'include_in_budget': true,
        },
        {
          'id': 'savings',
          'currency': 'EUR',
          'balance_minor': 80000,
          'include_in_budget': true,
          'goal_target_minor': 90000,
        },
      ];
      IncomeSource income(
        String id,
        String account,
        DateTime day, {
        bool include = true,
      }) => IncomeSource(
        id: id,
        name: id,
        accountId: account,
        amountMinor: 50000,
        kind: IncomeKind.salary,
        period: IncomePeriod.monthly,
        due: day,
        anchorDay: day.day,
        includeInBudget: include,
      );
      final sources = [
        income('overdue', 'eur', DateTime.utc(2027, 1, 23)),
        income('ignored', 'eur', DateTime.utc(2027, 1, 26), include: false),
        income('salary', 'eur', DateTime.utc(2027, 2, 4)),
        income('advance', 'eur', DateTime.utc(2027, 2, 15)),
        income('savings', 'savings', DateTime.utc(2027, 1, 27)),
      ];
      const settings = DailyBudgetSettings(horizon: BudgetHorizon.nextIncome);
      final through = settings.endDates(accounts, sources, today);
      expect(through, {'EUR': DateTime.utc(2027, 2, 3)});
      final budgets = monthBudget(
        accounts: accounts,
        today: today,
        through: through,
        payments: [
          PlannedPayment(
            id: 'rent',
            name: 'Rent',
            accountId: 'eur',
            amountMinor: 4500,
            due: DateTime.utc(2027, 2, 1),
            anchorDay: 1,
            period: PaymentPeriod.monthly,
          ),
          PlannedPayment(
            id: 'next',
            name: 'Next',
            accountId: 'eur',
            amountMinor: 2000,
            due: DateTime.utc(2027, 2, 4),
            anchorDay: 4,
            period: PaymentPeriod.monthly,
          ),
        ],
      );
      expect(budgets['EUR'], (
        free: BigInt.from(5000),
        reserved: BigInt.from(4500),
        daily: BigInt.from(500),
      ));
      expect(budgets['USD']!.daily, BigInt.from(200));

      const fixed = DailyBudgetSettings(
        mode: DailyBudgetMode.fixed,
        fixed: {'EUR': 450, 'USD': 300},
      );
      expect(fixed.dailyAmount(budgets['EUR']!.daily, 'EUR'), BigInt.from(450));
      expect(fixed.dailyAmount(budgets['USD']!.daily, 'USD'), BigInt.from(200));
      expect(fixed.dailyAmount(BigInt.from(-10), 'EUR'), BigInt.from(-10));
      const economy = DailyBudgetSettings(
        mode: DailyBudgetMode.economy,
        reservePercent: 15,
      );
      expect(
        economy.dailyAmount(budgets['EUR']!.daily, 'EUR'),
        BigInt.from(425),
      );
      expect(DailyBudgetSettings.fromJson(economy.toJson()).reservePercent, 15);
    },
  );
}
