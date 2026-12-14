import 'daily_budget.dart';
import 'finance_page.dart';
import 'money.dart';
import 'goal_artwork.dart';
import 'l10n/app_localizations.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

JournalEntry companionSnapshot(
  LedgerSnapshot snapshot,
  DailyBudgetSettings settings,
  AppLocalizations text,
  String locale,
  DateTime now, {
  required DateTime accessUntil,
  required DateTime widgetAccessUntil,
  required bool hide,
  required String owner,
}) {
  final active = snapshot.accounts.where((row) => row['archived'] != true);
  final upcoming =
      snapshot.payments.where((item) => !item.archived && !item.paused).toList()
        ..sort((a, b) => a.due.compareTo(b.due));
  final budgets = monthBudget(
    accounts: active,
    payments: snapshot.payments,
    debts: snapshot.debts,
    today: now,
    through: settings.endDates(active, snapshot.incomeSources, now),
  );
  final balances = <String, BigInt>{};
  for (final account in active.where(
    (row) => row['include_in_balance'] == true,
  )) {
    final currency = account['currency'] as String;
    balances[currency] =
        (balances[currency] ?? BigInt.zero) +
        BigInt.from(account['balance_minor'] as int);
  }
  final goals = active.where((goal) => goal['goal_target_minor'] is int);
  return {
    'owner': owner,
    'accessUntil': accessUntil.millisecondsSinceEpoch,
    'widgetAccessUntil': widgetAccessUntil.millisecondsSinceEpoch,
    'hide': hide,
    'labels': {
      'budget': text.availableToday,
      'balance': text.totalBalance,
      'income': text.financeIncome,
      'expense': text.financeExpense,
      'save': text.financeSave,
      'amount': text.financeAmount,
      'account': text.authAccount,
      'note': text.operationNote,
      'refresh': text.financeRefresh,
      'goals': text.goalsTitle,
      'payments': text.plannedPayments,
      'pending': text.syncPending,
    },
    'balance': [
      for (final item in balances.entries)
        hide
            ? '•••• ${item.key}'
            : formatExactMoney(item.value, item.key, locale),
    ],
    'budget': [
      for (final item in budgets.entries)
        hide
            ? '•••• ${item.key}'
            : formatExactMoney(
                settings.dailyAmount(item.value.daily, item.key),
                item.key,
                locale,
              ),
    ],
    'accounts': [
      for (final item in active)
        if (item['goal_target_minor'] == null)
          {
            'id': item['id'],
            'name': item['name'] ?? item['currency'],
            'currency': item['currency'],
          },
    ],
    'goals': [
      for (final goal in goals.take(5))
        {
          'name': goal['name'] ?? '',
          'progress':
              (goalRevealFraction(
                        goal['balance_minor'] as int,
                        goal['goal_target_minor'] as int,
                      ) *
                      100)
                  .round(),
        },
    ],
    'payments': [for (final item in upcoming.take(5)) item.name],
  };
}

JournalEntry? companionOperation(
  JournalEntry request,
  LedgerSnapshot snapshot,
  String owner,
) {
  final id = request['id'];
  final kind = request['kind'];
  final accountId = request['account'];
  final raw = request['amount'];
  final date = request['date'];
  if (request['owner'] != owner ||
      id is! String ||
      !_watchDraftId.hasMatch(id) ||
      (kind != 'income' && kind != 'expense') ||
      raw is! String ||
      date is! int ||
      date <= 0 ||
      date > 8640000000000000) {
    return null;
  }
  final account = snapshot.accounts
      .where(
        (row) =>
            row['id'] == accountId &&
            row['archived'] != true &&
            row['goal_target_minor'] == null,
      )
      .firstOrNull;
  if (account == null) return null;
  final amount = minorUnits(raw, account['currency'] as String);
  if (amount == null || amount <= 0) return null;
  final rawNote = request['note'];
  final note = rawNote is String ? rawNote.trim() : '';
  return {
    'client_id': 'watch/$id',
    'kind': kind,
    'account_id': accountId,
    'amount_minor': amount,
    'occurred_at': DateTime.fromMillisecondsSinceEpoch(
      date,
      isUtc: true,
    ).toIso8601String(),
    if (note.isNotEmpty)
      'note': note.length <= 250 ? note : note.substring(0, 250),
  };
}

final _watchDraftId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);
