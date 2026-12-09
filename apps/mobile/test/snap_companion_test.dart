import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/daily_budget.dart';
import 'package:snap_mobile/l10n/app_localizations_en.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:snap_mobile/snap_companion.dart';

void main() {
  final today = DateTime(2027, 1, 25);
  final ledger = LedgerSnapshot(
    syncedAt: today,
    accounts: [
      {
        'id': 'cash',
        'name': 'Cash',
        'currency': 'EUR',
        'balance_minor': 4200,
        'include_in_balance': true,
        'include_in_budget': true,
      },
      {
        'id': 'goal',
        'name': 'Trip',
        'currency': 'EUR',
        'balance_minor': 250,
        'goal_target_minor': 1000,
      },
    ],
    operations: [],
  );

  test('hidden companion snapshot contains no monetary amounts', () {
    final payload = companionSnapshot(
      ledger,
      const DailyBudgetSettings(),
      AppLocalizationsEn(),
      'en',
      today,
      owner: 'owner',
      accessUntil: today.add(const Duration(minutes: 5)),
      widgetAccessUntil: today.add(const Duration(days: 1)),
      hide: true,
    );
    expect(payload['balance'], ['•••• EUR']);
    expect(payload['budget'], ['•••• EUR']);
    expect(payload['goals'], [
      {'name': 'Trip', 'progress': 25},
    ]);
    expect(payload['accounts'], [
      {'id': 'cash', 'name': 'Cash', 'currency': 'EUR'},
    ]);
  });

  test(
    'watch drafts are scoped to their owner and keep a stable operation ID',
    () {
      final draft = {
        'id': 'b41827e7-9e0f-4bb3-9c95-8c83c0ca8d32',
        'owner': 'owner',
        'kind': 'expense',
        'account': 'cash',
        'amount': '12,30',
        'date': today.millisecondsSinceEpoch,
      };
      final operation = companionOperation(draft, ledger, 'owner');
      expect(operation?['amount_minor'], 1230);
      expect(operation?['client_id'], 'watch/${draft['id']}');
      expect(companionOperation(draft, ledger, 'owner'), operation);
      expect(companionOperation(draft, ledger, 'another owner'), isNull);
      expect(
        companionOperation({...draft, 'account': 'goal'}, ledger, 'owner'),
        isNull,
      );
    },
  );
}
