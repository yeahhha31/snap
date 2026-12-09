part of 'local_ledger.dart';

typedef _GoalRule = ({String id, GoalAutomation rule, GoalPriority priority});

extension LocalGoalAutomation on LocalLedger {
  Future<void> saveGoalAutomation(String goalId, GoalAutomation? rule) =>
      _write((snapshot) {
        final index = LocalLedger._accountIndex(snapshot.accounts, goalId);
        final goal = snapshot.accounts[index];
        if (goal['goal_target_minor'] is! int) throw LedgerInvalid.account;
        if (rule?.enabled == true && !canUsePlus) throw LedgerInvalid.freeTier;
        if (rule != null) {
          final source =
              snapshot.accounts[LocalLedger._accountIndex(
                snapshot.accounts,
                rule.sourceId,
              )];
          if (source['archived'] == true ||
              source['goal_target_minor'] != null ||
              source['currency'] != goal['currency'] ||
              rule.incomeBasisPoints < 0 ||
              rule.incomeBasisPoints > 10000 ||
              [rule.salaryMinor, rule.roundUpMinor, rule.protectedMinor].any(
                (amount) => amount < 0 || amount > LocalLedger._amountLimit,
              ) ||
              (rule.enabled && !rule.hasMethod)) {
            throw LedgerInvalid.account;
          }
        }
        final accounts = [...snapshot.accounts]
          ..[index] = {...goal, 'goal_automation': rule?.toJson()};
        return snapshot.updated(accounts: accounts);
      });

  Future<void> runGoalAutomation(DateTime now) async {
    if (!canUsePlus) return;
    final initial = await read();
    if (initial == null ||
        !initial.accounts.any((row) {
          final rule = GoalAutomation.fromAccount(row);
          return rule?.enabled == true &&
              (rule!.dailyLeftover || rule.beforeSalary);
        })) {
      return;
    }
    await _write((snapshot) {
      if (!canUsePlus) return snapshot;
      final today = calendarDay(now);
      final yesterday = today.subtract(const Duration(days: 1));
      var next = snapshot;
      for (final account in snapshot.accounts) {
        if (account['archived'] == true ||
            account['goal_target_minor'] != null) {
          continue;
        }
        final id = account['id'] as String;
        final rules = _goalRules(next, id);
        final daily = rules.where((item) => item.rule.dailyLeftover).toList();
        if (daily.isNotEmpty) {
          final checkpoint = account['goal_budget_checkpoint'] as JournalEntry?;
          final previous = DateTime.tryParse(
            checkpoint?['day'] as String? ?? '',
          );
          if (previous != today) {
            if (previous == yesterday && checkpoint != null) {
              final started = DateTime.parse(checkpoint['started'] as String);
              final used = next.operations
                  .where(
                    (row) =>
                        row['kind'] == 'expense' &&
                        row['account_id'] == id &&
                        DateTime.parse(row['occurred_at'] as String)
                            .isAfter(started) &&
                        calendarDay(
                              DateTime.parse(row['occurred_at'] as String)
                                  .toLocal(),
                            ) ==
                            yesterday,
                  )
                  .fold<BigInt>(
                    BigInt.zero,
                    (sum, row) => sum + BigInt.from(row['amount_minor'] as int),
                  );
              final cap = BigInt.from(checkpoint['daily_minor'] as int) - used;
              next = _allocateGoalTransfers(
                next,
                next.accounts[LocalLedger._accountIndex(next.accounts, id)],
                daily,
                {for (final item in daily) item.id: cap},
                cap: cap,
                trigger: 'daily/$id/${yesterday.toIso8601String()}',
                date: now,
              );
            }
            final index = LocalLedger._accountIndex(next.accounts, id);
            final source = next.accounts[index];
            final remainingDays =
                DateTime.utc(today.year, today.month + 1, 0).day -
                today.day +
                1;
            final dailyAmount =
                _availableForGoals(next, source, today) ~/
                BigInt.from(remainingDays);
            final rows = [...next.accounts]
              ..[index] = {
                ...source,
                'goal_budget_checkpoint': {
                  'day': today.toIso8601String(),
                  'started': now.toUtc().toIso8601String(),
                  'daily_minor': dailyAmount > BigInt.zero
                      ? dailyAmount.toInt()
                      : 0,
                },
              };
            next = next.updated(accounts: rows);
          }
        }
        final salaryRules = rules
            .where((item) => item.rule.beforeSalary)
            .toList();
        final tomorrow = today.add(const Duration(days: 1));
        final salaryDue = next.incomeSources.any(
          (item) =>
              !item.archived &&
              item.kind == IncomeKind.salary &&
              item.accountId == id &&
              item.due == tomorrow,
        );
        if (salaryRules.isNotEmpty && salaryDue) {
          final cap = BigInt.from(LocalLedger._amountLimit);
          next = _allocateGoalTransfers(
            next,
            next.accounts[LocalLedger._accountIndex(next.accounts, id)],
            salaryRules,
            {for (final item in salaryRules) item.id: cap},
            cap: cap,
            trigger: 'before-salary/$id/${tomorrow.toIso8601String()}',
            date: now,
            through: tomorrow,
          );
        }
      }
      return next;
    });
  }

  List<_GoalRule> _goalRules(LedgerSnapshot snapshot, String sourceId) =>
      [
        for (final account in snapshot.accounts)
          if (account['archived'] != true &&
              account['goal_paused'] != true &&
              account['goal_target_minor'] is int &&
              account['balance_minor'] < account['goal_target_minor'])
            if (GoalAutomation.fromAccount(account) case final rule?
                when rule.enabled && rule.sourceId == sourceId)
              (
                id: account['id'] as String,
                rule: rule,
                priority: goalPriority(account['goal_priority']),
              ),
      ]..sort((a, b) {
        final order = a.priority.index.compareTo(b.priority.index);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });

  BigInt _availableForGoals(
    LedgerSnapshot snapshot,
    JournalEntry source,
    DateTime day,
  ) {
    final account = {...source, 'include_in_budget': true};
    final currency = account['currency'] as String;
    return monthBudget(
      accounts: [account],
      payments: snapshot.payments,
      debts: snapshot.debts,
      today: day,
    )[currency]!.free;
  }

  LedgerSnapshot _recordWithGoalAutomation(
    LedgerSnapshot snapshot,
    JournalEntry entry,
  ) {
    final recorded = _record(snapshot, entry);
    final kind = entry['kind'];
    if (!canUsePlus ||
        identical(recorded, snapshot) ||
        (kind != 'income' && kind != 'expense')) {
      return recorded;
    }
    final id = entry['account_id'] as String;
    final account =
        recorded.accounts[LocalLedger._accountIndex(recorded.accounts, id)];
    if (account['goal_target_minor'] != null) return recorded;
    final rules = _goalRules(recorded, id);
    if (rules.isEmpty) return recorded;
    final date = DateTime.parse(entry['occurred_at'] as String).toLocal();
    final amount = BigInt.from(entry['amount_minor'] as int);
    final trigger = entry['client_id'] as String;
    final requested = <String, BigInt>{};
    var maximum = BigInt.zero;
    for (final item in rules) {
      final rule = item.rule;
      final step = BigInt.from(rule.roundUpMinor);
      final isSalary =
          entry['category'] == 'salary' &&
          recorded.incomeSources
                  .where((source) => source.id == entry['income_source_id'])
                  .firstOrNull
                  ?.kind !=
              IncomeKind.advance;
      final contribution = kind == 'income'
          ? amount * BigInt.from(rule.incomeBasisPoints) ~/ BigInt.from(10000) +
                (isSalary ? BigInt.from(rule.salaryMinor) : BigInt.zero)
          : step == BigInt.zero || entry['planned_payment_id'] != null
          ? BigInt.zero
          : (step - amount % step) % step;
      requested[item.id] = contribution;
      if (contribution > maximum) maximum = contribution;
    }

    return _allocateGoalTransfers(
      recorded,
      account,
      rules,
      requested,
      cap: kind == 'income' ? amount : maximum,
      trigger: trigger,
      date: date,
    );
  }

  LedgerSnapshot _allocateGoalTransfers(
    LedgerSnapshot snapshot,
    JournalEntry source,
    List<_GoalRule> rules,
    Map<String, BigInt> requested, {
    required BigInt cap,
    required String trigger,
    required DateTime date,
    DateTime? through,
  }) {
    var updated = snapshot;
    final sourceId = source['id'] as String;
    if (snapshot.operations.any(
      (row) => row['goal_trigger'] == trigger && row['account_id'] == sourceId,
    )) {
      return snapshot;
    }
    final protection = rules.fold<BigInt>(BigInt.zero, (current, entry) {
      final amount = BigInt.from(entry.rule.protectedMinor);
      return amount > current ? amount : current;
    });
    final available = through == null
        ? _availableForGoals(snapshot, source, date)
        : monthBudget(
            accounts: [
              {...source, 'include_in_budget': true},
            ],
            payments: snapshot.payments,
            debts: snapshot.debts,
            today: date,
            through: {source['currency'] as String: through},
          )[source['currency']]!.free;
    var unallocated = [
      cap,
      available - protection,
    ].reduce((a, b) => a < b ? a : b);
    for (final item in rules) {
      if (unallocated <= BigInt.zero) break;
      final goal = updated
          .accounts[LocalLedger._accountIndex(updated.accounts, item.id)];
      if (goal['currency'] != source['currency']) continue;
      final remaining =
          BigInt.from(goal['goal_target_minor'] as int) -
          BigInt.from(goal['balance_minor'] as int);
      final amount = [
        requested[item.id] ?? BigInt.zero,
        unallocated,
        remaining,
        BigInt.from(LocalLedger._amountLimit) -
            BigInt.from(goal['balance_minor'] as int),
      ].reduce((a, b) => a < b ? a : b);
      final operationId =
          'goal/${Uri.encodeComponent(item.id)}/${Uri.encodeComponent(trigger)}';
      if (amount <= BigInt.zero ||
          LocalLedger._operationIndex(updated, operationId) >= 0) {
        continue;
      }
      updated = _record(updated, {
        'client_id': operationId,
        'kind': 'transfer',
        'account_id': sourceId,
        'destination_id': item.id,
        'amount_minor': amount.toInt(),
        'occurred_at': date.toUtc().toIso8601String(),
        'name': goal['name'] ?? '',
        'goal_trigger': trigger,
      });
      unallocated -= amount;
    }
    return updated;
  }
}
