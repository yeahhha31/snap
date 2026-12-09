import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/history_query.dart';
import 'package:snap_mobile/offline_journal.dart';

void main() {
  final accounts = <Object?, JournalEntry>{
    'wallet': {'id': 'wallet', 'name': 'Wallet', 'currency': 'EUR'},
    'card': {'id': 'card', 'name': 'USD card', 'currency': 'USD'},
  };
  final morning = DateTime(2026, 12, 8, 8);
  final evening = DateTime(2026, 12, 8, 23, 58);

  JournalEntry entry(
    String id,
    String kind,
    String source,
    DateTime date,
    int amount,
  ) => {
    'client_id': id,
    'kind': kind,
    'account_id': source,
    'occurred_at': date.toUtc().toIso8601String(),
    'amount_minor': amount,
  };

  final entries = [
    {
      ...entry('coffee', 'expense', 'wallet', morning, 350),
      'category': 'dining',
      'note': 'Coffee with friends',
      'tags': ['weekend'],
    },
    {...entry('usd', 'expense', 'card', evening, 1800), 'category': 'travel'},
    {
      ...entry('fx', 'exchange', 'wallet', evening, 2000),
      'destination_id': 'card',
      'destination_amount_minor': 2340,
    },
    entry('debt', 'debt_cost_out', 'wallet', evening, 100),
    entry('income', 'income', 'wallet', DateTime(2026, 12, 7, 23, 59), 100000),
  ];

  List<HistoryDay> result(HistoryQuery query, {bool amounts = true}) =>
      queryHistory(
        entries,
        accounts,
        query,
        searchAmounts: amounts,
        categoryName: (key) => key == 'dining' ? 'Cafés and restaurants' : key,
        kindName: (key) => key,
      );

  test(
    'uses local calendar days and keeps expense totals per original currency',
    () {
      final days = result(const HistoryQuery());
      expect(days.map((day) => day.date.day), [8, 7]);
      expect(days.first.expenses, {
        'EUR': BigInt.from(350),
        'USD': BigInt.from(1800),
      });
      expect(days.first.entries.map((row) => row['client_id']), [
        'usd',
        'fx',
        'debt',
        'coffee',
      ]);
      expect(days.last.expenses, isEmpty);
    },
  );

  test('finds notes, tags, translated categories, and exact amounts', () {
    for (final needle in ['COFFEE', 'weekend', 'cafés', '3,50 EUR', '−3.50']) {
      expect(
        result(HistoryQuery(search: needle)).single.entries.single['client_id'],
        'coffee',
      );
    }
    expect(
      result(const HistoryQuery(search: '1,000.00 EUR'))
          .single
          .entries
          .single['client_id'],
      'income',
    );
    expect(
      result(const HistoryQuery(search: '23.40 USD'))
          .single
          .entries
          .single['client_id'],
      'fx',
    );
    expect(result(const HistoryQuery(search: '3.50 USD')), isEmpty);
    expect(result(const HistoryQuery(search: '3.50'), amounts: false), isEmpty);
  });

  test(
    'combines filters, includes both legs of an exchange and reverses ordering',
    () {
      final cut = result(
        HistoryQuery(
          kind: HistoryKind.expense,
          account: 'wallet',
          currency: 'EUR',
          category: 'dining',
          from: DateTime(2026, 12, 8),
          through: DateTime(2026, 12, 8),
        ),
      );
      expect(cut.single.entries.single['client_id'], 'coffee');
      expect(
        result(
          const HistoryQuery(
            kind: HistoryKind.transfer,
            currency: 'USD',
            account: 'card',
          ),
        ).single.entries.single['client_id'],
        'fx',
      );
      final oldest = result(const HistoryQuery(newestFirst: false));
      expect(oldest.first.entries.single['client_id'], 'income');
      expect(oldest.last.entries.first['client_id'], 'coffee');
    },
  );
}
