import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/overview_balance.dart';

void main() {
  test(
    'balance series follows posted legs by currency and included account',
    () {
      final accounts = <JournalEntry>[
        {'id': 'cash', 'currency': 'EUR'},
        {'id': 'bank', 'currency': 'EUR'},
        {'id': 'dollars', 'currency': 'USD'},
      ];
      JournalEntry operation(
        int day,
        String kind,
        String account,
        int amount, {
        String? destination,
        int? received,
      }) => {
        'occurred_at': DateTime(2026, 12, day, 9).toIso8601String(),
        'kind': kind,
        'account_id': account,
        'amount_minor': amount,
        'destination_id': ?destination,
        'destination_amount_minor': ?received,
      };
      final operations = [
        operation(1, 'income', 'cash', 200),
        operation(2, 'transfer', 'cash', 50, destination: 'bank'),
        operation(
          3,
          'exchange',
          'cash',
          100,
          destination: 'dollars',
          received: 110,
        ),
        operation(3, 'expense', 'excluded', 1000),
        operation(4, 'expense', 'cash', 1000),
      ];
      List<BigInt> series(String currency, int balance) =>
          overviewBalanceSeries(
            includedAccounts: accounts,
            operations: operations,
            currency: currency,
            balance: BigInt.from(balance),
            now: DateTime(2026, 12, 3, 10),
          );

      expect(series('EUR', 1000), [900, 1100, 1100, 1000].map(BigInt.from));
      expect(series('USD', 610), [500, 500, 500, 610].map(BigInt.from));
    },
  );
}
