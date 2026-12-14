import 'finance_page.dart';
import 'money.dart';
import 'monthly_activity.dart';
import 'offline_journal.dart';

enum HistoryKind { all, income, expense, transfer }

class HistoryQuery {
  const HistoryQuery({
    this.kind = HistoryKind.all,
    this.search = '',
    this.account,
    this.currency,
    this.category,
    this.from,
    this.through,
    this.newestFirst = true,
  });

  final HistoryKind kind;
  final String search;
  final String? account;
  final String? currency;
  final String? category;
  final DateTime? from;
  final DateTime? through;
  final bool newestFirst;

  HistoryQuery changeTab({HistoryKind? kind, String? search}) => HistoryQuery(
    kind: kind ?? this.kind,
    search: search ?? this.search,
    account: account,
    currency: currency,
    category: category,
    from: from,
    through: through,
    newestFirst: newestFirst,
  );

  bool get hasFilters =>
      account != null ||
      currency != null ||
      category != null ||
      from != null ||
      through != null ||
      !newestFirst;
}

typedef HistoryDay = ({
  DateTime date,
  List<JournalEntry> entries,
  Map<String, BigInt> expenses,
});

DateTime _day(DateTime date) => DateTime.utc(date.year, date.month, date.day);

/// Groups filtered entries by the user's local calendar date. Expense totals
/// contain only ordinary expenses and are kept in their original currencies.
List<HistoryDay> queryHistory(
  Iterable<JournalEntry> entries,
  Map<Object?, JournalEntry> accounts,
  HistoryQuery query, {
  required String Function(String) categoryName,
  required String Function(String) kindName,
  bool searchAmounts = true,
  String locale = 'en',
}) {
  final needle = query.search.trim().toLowerCase();
  final start = query.from == null ? null : _day(query.from!);
  final end = query.through == null ? null : _day(query.through!);
  final matched = <({JournalEntry entry, DateTime time, String? currency})>[];

  for (final entry in entries) {
    final kind = entry['kind'] as String;
    final includesKind = switch (query.kind) {
      HistoryKind.all => true,
      HistoryKind.income => kind == 'income',
      HistoryKind.expense => kind == 'expense' || kind == 'refund',
      HistoryKind.transfer => kind == 'transfer' || kind == 'exchange',
    };
    if (!includesKind) continue;
    final source = accounts[entry['account_id']];
    final destination = accounts[entry['destination_id']];
    final sourceCurrency = source?['currency'] as String?;
    final destinationCurrency = destination?['currency'] as String?;
    final time = DateTime.tryParse(entry['occurred_at'] as String? ?? '')
        ?.toLocal();
    final category = activityCategory(entry);
    if (time == null ||
        (query.account != null &&
            query.account != entry['account_id'] &&
            query.account != entry['destination_id']) ||
        (query.currency != null &&
            query.currency != sourceCurrency &&
            query.currency != destinationCurrency) ||
        (query.category != null && query.category != category)) {
      continue;
    }
    final day = _day(time);
    if ((start != null && day.isBefore(start)) ||
        (end != null && day.isAfter(end))) {
      continue;
    }
    if (needle.isNotEmpty) {
      final tags = entry['tags'];
      final values = [
        entry['note'],
        entry['memo'],
        entry['name'],
        source?['name'],
        destination?['name'],
        sourceCurrency,
        destinationCurrency,
        categoryName(category),
        kindName(kind),
        if (tags is List) ...tags,
      ];
      final matchesText = values.whereType<String>().any(
        (value) => value.toLowerCase().contains(needle),
      );
      final matchesAmount =
          searchAmounts &&
          (_matchesAmount(
                needle,
                sourceCurrency,
                entry['amount_minor'],
                locale,
              ) ||
              _matchesAmount(
                needle,
                destinationCurrency,
                entry['destination_amount_minor'],
                locale,
              ));
      if (!matchesText && !matchesAmount) continue;
    }
    matched.add((entry: entry, time: time, currency: sourceCurrency));
  }

  matched.sort((a, b) {
    final byTime = a.time.compareTo(b.time);
    final order = byTime == 0
        ? (a.entry['client_id'] as String).compareTo(
            b.entry['client_id'] as String,
          )
        : byTime;
    return query.newestFirst ? -order : order;
  });
  final days = <DateTime, HistoryDay>{};
  for (final row in matched) {
    final date = _day(row.time);
    final day = days.putIfAbsent(
      date,
      () => (date: date, entries: [], expenses: {}),
    );
    day.entries.add(row.entry);
    final currency = row.currency;
    if (row.entry['kind'] == 'expense' && currency != null) {
      final amount = BigInt.from(row.entry['amount_minor'] as int);
      day.expenses.update(
        currency,
        (sum) => sum + amount,
        ifAbsent: () => amount,
      );
    }
  }
  return days.values.toList();
}

bool _matchesAmount(
  String query,
  String? currency,
  Object? amount,
  String locale,
) {
  if (currency == null || amount is! int) return false;
  final separateCurrency = RegExp(r'^(.+?)\s+([a-z]{3})$').firstMatch(query);
  if (separateCurrency != null &&
      separateCurrency[2] != currency.toLowerCase()) {
    return false;
  }
  final number = (separateCurrency?[1] ?? query).replaceAll(
    RegExp(r'[\s\u00a0\u202f]'),
    '',
  );
  final parsed = minorUnits(number.replaceFirst('−', '-'), currency);
  if (parsed?.abs() == amount) return true;
  final rendered = formatMoney(amount, currency, locale)
      .split(' ')
      .where((part) => part != currency)
      .join()
      .replaceAll(RegExp(r'[\s\u00a0\u202f]'), '');
  return number.replaceFirst(RegExp(r'^[-−+]'), '') == rendered;
}
