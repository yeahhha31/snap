import 'package:flutter/foundation.dart';

import 'debt.dart';
import 'debt_schedule.dart';
import 'finance_categories.dart';
import 'offline_journal.dart';
import 'income_source.dart';
import 'goal_automation.dart';
import 'goal_plan.dart';
import 'planned_payment.dart';
import 'subscription_details.dart';

part 'ledger_merge.dart';
part 'local_income.dart';
part 'local_goal_automation.dart';

bool isManualOperation(JournalEntry entry) =>
    const {
      'income',
      'expense',
      'transfer',
      'exchange',
    }.contains(entry['kind']) &&
    entry['planned_payment_id'] == null &&
    entry['debt_id'] == null &&
    entry['income_source_id'] == null &&
    entry['goal_trigger'] == null;

int refundableAmount(JournalEntry expense, Iterable<JournalEntry> operations) {
  if (expense['kind'] != 'expense') return 0;
  return operations.fold(expense['amount_minor'] as int, (remaining, row) {
    return row['kind'] == 'refund' && row['refund_of'] == expense['client_id']
        ? remaining - (row['amount_minor'] as int)
        : remaining;
  });
}

enum LedgerInvalid implements Exception {
  account,
  operation,
  limit,
  payment,
  debt,
  income,
  freeTier,
}

class LocalLedger extends ChangeNotifier {
  LocalLedger(this._journal, {this.enforceFreeTier = false});

  final bool enforceFreeTier;
  bool Function()? _canUsePlus;

  void bindPlusAccess(bool Function() canUsePlus) {
    _canUsePlus = canUsePlus;
  }

  final Future<OfflineJournal> Function() _journal;
  static const _amountLimit = 1000000000000000;

  Future<LedgerSnapshot?> read() async => (await _journal()).deviceLedger();

  Future<JournalEntry?> readDeviceSyncState() async =>
      (await _journal()).deviceSyncState();

  Future<void> saveDeviceSyncState(JournalEntry state) async =>
      (await _journal()).saveDeviceSyncState(state);

  Future<bool> restoreCloudSnapshot(
    LedgerSnapshot remote,
    JournalEntry state,
    bool Function(LedgerSnapshot?) isExpected,
  ) async {
    final restored = await (await _journal()).restoreDeviceSync(
      remote,
      state,
      isExpected,
    );
    if (restored) notifyListeners();
    return restored;
  }

  LedgerSnapshot? mergeSnapshots(
    LedgerSnapshot base,
    LedgerSnapshot local,
    LedgerSnapshot remote,
  ) {
    final merged = _mergeLedger(base, local, remote);
    if (merged == null || !enforceFreeTier || canUsePlus) return merged;
    final localCounts = _freeCounts(local);
    final remoteCounts = _freeCounts(remote);
    for (final (index, count) in _freeCounts(merged).indexed) {
      if (count > 1 &&
          count > localCounts[index] &&
          count > remoteCounts[index]) {
        return null;
      }
    }
    return merged;
  }

  Future<LedgerSnapshot?> recoverySnapshot() async =>
      (await _journal()).deviceRecovery();

  Future<void> _write(LedgerSnapshot Function(LedgerSnapshot) update) async {
    await (await _journal()).updateDeviceLedger((current) {
      final before =
          current ??
          LedgerSnapshot(
            accounts: [],
            operations: [],
            syncedAt: DateTime.now(),
          );
      final next = update(before);
      if (enforceFreeTier && !canUsePlus) {
        final previousCounts = _freeCounts(before);
        for (final (index, count) in _freeCounts(next).indexed) {
          if (count > 1 && count > previousCounts[index]) {
            throw LedgerInvalid.freeTier;
          }
        }
      }
      return next;
    });
    notifyListeners();
  }

  static List<int> _freeCounts(LedgerSnapshot snapshot) {
    final active = snapshot.accounts.where((row) => row['archived'] != true);
    final bank = active.where((row) => row['goal_target_minor'] == null);
    final savings = active.where((row) => row['goal_target_minor'] != null);
    return [
      bank.length,
      savings.length,
      active.map((row) => row['currency']).toSet().length,
      snapshot.payments.where((row) => !row.archived).length,
      snapshot.debts.where((row) => !row.archived && !row.isSettled).length,
    ];
  }

  Future<void> createAccount(JournalEntry entry) => _write((snapshot) {
    final accounts = snapshot.accounts;
    final opening = entry['opening_minor'] as int;
    final id = entry['id'] as String;
    if (accounts.any((row) => row['id'] == id)) {
      throw LedgerInvalid.account;
    }
    return snapshot.updated(
      accounts: [
        ...accounts,
        {...entry, 'balance_minor': _checkAmount(opening)},
      ],
    );
  });

  Future<void> updateAccount(String id, JournalEntry settings) =>
      _write((snapshot) {
        final accounts = snapshot.accounts;
        final index = _accountIndex(accounts, id);
        final updated = [...accounts];
        final row = accounts[index];
        if (row['goal_deleted'] == true) throw LedgerInvalid.account;
        updated[index] = {
          ...row,
          for (final field in [
            'name',
            'account_type',
            'archived',
            'include_in_balance',
            'include_in_budget',
            'goal_target_minor',
            'goal_model',
            'goal_priority',
            'goal_deadline',
            'goal_paused',
          ])
            if (settings.containsKey(field)) field: settings[field],
        };
        return snapshot.updated(accounts: updated);
      });

  Future<void> deleteGoal(String id) => _write((snapshot) {
    final index = _accountIndex(snapshot.accounts, id);
    final goal = snapshot.accounts[index];
    if (goal['goal_target_minor'] is! int || goal['balance_minor'] != 0) {
      throw LedgerInvalid.account;
    }
    if (goal['goal_deleted'] == true) return snapshot;
    final accounts = [...snapshot.accounts]
      ..[index] = {...goal, 'goal_deleted': true, 'archived': true};
    return snapshot.updated(accounts: accounts);
  });

  Future<void> restoreGoal(String id) => _write((snapshot) {
    final index = _accountIndex(snapshot.accounts, id);
    final goal = snapshot.accounts[index];
    if (goal['goal_target_minor'] is! int || goal['goal_deleted'] != true) {
      throw LedgerInvalid.account;
    }
    final accounts = [...snapshot.accounts]
      ..[index] = {...goal, 'goal_deleted': false, 'archived': false};
    return snapshot.updated(accounts: accounts);
  });

  Future<void> markGoalReached(String id) => _write((snapshot) {
    final index = _accountIndex(snapshot.accounts, id);
    final goal = snapshot.accounts[index];
    final target = goal['goal_target_minor'];
    if (goal['archived'] == true ||
        target is! int ||
        (goal['balance_minor'] as int) < target) {
      throw LedgerInvalid.account;
    }
    if (goal['goal_reached_target_minor'] == target) return snapshot;
    final accounts = [...snapshot.accounts]
      ..[index] = {...goal, 'goal_reached_target_minor': target};
    return snapshot.updated(accounts: accounts);
  });

  Future<void> record(JournalEntry entry) => _write((snapshot) {
    if (entry['kind'] == 'refund' ||
        entry.containsKey('refund_of') ||
        entry.containsKey('income_source_id') ||
        entry.containsKey('goal_trigger')) {
      throw LedgerInvalid.operation;
    }
    return _recordWithGoalAutomation(snapshot, entry);
  });

  Future<void> recordRefund({
    required String id,
    required String purchaseId,
    required int amount,
    required DateTime date,
  }) => _write((snapshot) {
    final index = _operationIndex(snapshot, purchaseId);
    if (index < 0) throw LedgerInvalid.operation;
    final purchase = snapshot.operations[index];
    final entry = <String, dynamic>{
      'client_id': id,
      'kind': 'refund',
      'refund_of': purchaseId,
      'account_id': purchase['account_id'],
      'amount_minor': _positive(amount),
      'occurred_at': date.toUtc().toIso8601String(),
    };
    if (_operationIndex(snapshot, id) < 0) _validateRefund(snapshot, entry);
    return _record(snapshot, entry, restore: true);
  });

  static void _validateRefund(LedgerSnapshot snapshot, JournalEntry entry) {
    final index = _operationIndex(snapshot, entry['refund_of']);
    if (index < 0) throw LedgerInvalid.operation;
    final purchase = snapshot.operations[index];
    if (entry['account_id'] != purchase['account_id'] ||
        _positive(entry['amount_minor']) >
            refundableAmount(purchase, snapshot.operations) ||
        DateTime.parse(entry['occurred_at'] as String)
            .isBefore(DateTime.parse(purchase['occurred_at'] as String))) {
      throw LedgerInvalid.operation;
    }
  }

  bool get canUsePlus => _canUsePlus?.call() == true;

  Future<void> categorize(String clientId, String? category) =>
      _write((snapshot) => _categorize(snapshot, {clientId}, category));

  Future<void> categorizeMany(Set<String> ids, String? category) =>
      _write((snapshot) {
        if (!canUsePlus) throw LedgerInvalid.freeTier;
        if (ids.length < 2) throw LedgerInvalid.operation;
        return _categorize(snapshot, ids, category);
      });

  LedgerSnapshot _categorize(
    LedgerSnapshot snapshot,
    Set<String> ids,
    String? category,
  ) {
    final remaining = {...ids};
    final operations = [
      for (final row in snapshot.operations)
        if (remaining.remove(row['client_id']))
          _withCategory(row, category)
        else
          row,
    ];
    if (remaining.isNotEmpty) throw LedgerInvalid.operation;
    return snapshot.updated(operations: operations);
  }

  static JournalEntry _withCategory(JournalEntry row, String? category) {
    final kinds = categoriesFor(row['kind'] as String);
    if (kinds.isEmpty || (category != null && !kinds.contains(category))) {
      throw LedgerInvalid.operation;
    }
    final updated = {...row}..remove('category');
    updated.putIfAbsent('initial_category', () => row['category']);
    if (category != null) updated['category'] = category;
    return updated;
  }

  Future<void> editOperation(JournalEntry expected, JournalEntry entry) =>
      _write((snapshot) {
        final index = _operationIndex(snapshot, expected['client_id']);
        if (index < 0 ||
            !isManualOperation(expected) ||
            !isManualOperation(entry) ||
            entry['client_id'] != expected['client_id'] ||
            entry.containsKey('refund_of') ||
            entry.containsKey('goal_trigger') ||
            _hasGoalTransfers(snapshot, expected)) {
          throw LedgerInvalid.operation;
        }
        final current = snapshot.operations[index];
        final edited = <String, dynamic>{
          ...current,
          ...entry,
          'initial_record': _originalRecord(current),
        };
        for (final field in [
          'name',
          'note',
          'memo',
          'tags',
          'category',
          'destination_id',
          'destination_amount_minor',
          'initial_category',
        ]) {
          if (!entry.containsKey(field)) edited.remove(field);
        }
        if (_sameEntry(current, edited)) return snapshot;
        if (!_sameEntry(current, expected)) {
          throw LedgerInvalid.operation;
        }
        if (_hasRefunds(snapshot, current) &&
            (edited['account_id'] != current['account_id'] ||
                edited['occurred_at'] != current['occurred_at'] ||
                edited['kind'] != 'expense' ||
                refundableAmount(edited, snapshot.operations) < 0)) {
          throw LedgerInvalid.operation;
        }
        final operations = [...snapshot.operations]..[index] = edited;
        return snapshot.updated(
          accounts: _changeOperationBalances(
            snapshot.accounts,
            previous: current,
            next: edited,
          ),
          operations: operations,
        );
      });

  Future<void> deleteOperation(JournalEntry expected) => _write((snapshot) {
    final index = _operationIndex(snapshot, expected['client_id']);
    if ((!isManualOperation(expected) && expected['kind'] != 'refund') ||
        index < 0 ||
        _hasRefunds(snapshot, expected) ||
        _hasGoalTransfers(snapshot, expected) ||
        !_sameEntry(snapshot.operations[index], expected)) {
      throw LedgerInvalid.operation;
    }
    return snapshot.updated(
      accounts: _changeOperationBalances(snapshot.accounts, previous: expected),
      operations: [...snapshot.operations]..removeAt(index),
    );
  });

  Future<void> restoreOperation(JournalEntry entry) => _write((snapshot) {
    if (!isManualOperation(entry) && entry['kind'] != 'refund') {
      throw LedgerInvalid.operation;
    }
    final index = _operationIndex(snapshot, entry['client_id']);
    if (index >= 0) {
      if (!_sameEntry(snapshot.operations[index], entry)) {
        throw LedgerInvalid.operation;
      }
      return snapshot;
    }
    if (entry['kind'] == 'refund') _validateRefund(snapshot, entry);
    return snapshot.updated(
      accounts: _changeOperationBalances(
        snapshot.accounts,
        next: entry,
        restore: true,
      ),
      operations: [entry, ...snapshot.operations],
    );
  });

  static bool _sameEntry(Object? first, Object? second) {
    if (first is Map && second is Map) {
      return first.length == second.length &&
          first.entries.every(
            (entry) =>
                second.containsKey(entry.key) &&
                _sameEntry(entry.value, second[entry.key]),
          );
    }
    if (first is List && second is List) {
      return first.length == second.length &&
          first.indexed.every(
            (entry) => _sameEntry(entry.$2, second[entry.$1]),
          );
    }
    return first == second;
  }

  static bool _hasGoalTransfers(LedgerSnapshot snapshot, JournalEntry entry) =>
      snapshot.operations.any(
        (row) => row['goal_trigger'] == entry['client_id'],
      );

  static bool _hasRefunds(LedgerSnapshot snapshot, JournalEntry entry) =>
      snapshot.operations.any((row) => row['refund_of'] == entry['client_id']);

  static int _operationIndex(LedgerSnapshot snapshot, Object? id) =>
      snapshot.operations.indexWhere((row) => row['client_id'] == id);

  static JournalEntry _originalRecord(JournalEntry entry) {
    if (entry['initial_record'] case final Map<String, dynamic> original) {
      return original;
    }
    final original = {...entry};
    if (original.containsKey('initial_category')) {
      final initial = original.remove('initial_category');
      original.remove('category');
      if (initial != null) original['category'] = initial;
    }
    return original;
  }

  LedgerSnapshot _record(
    LedgerSnapshot snapshot,
    JournalEntry entry, {
    bool restore = false,
  }) {
    final operations = snapshot.operations;
    final index = _operationIndex(snapshot, entry['client_id']);
    if (index >= 0) {
      if (!_sameEntry(_originalRecord(operations[index]), entry)) {
        throw LedgerInvalid.operation;
      }
      return snapshot;
    }
    return snapshot.updated(
      accounts: _changeOperationBalances(
        snapshot.accounts,
        next: entry,
        restore: restore,
      ),
      operations: [entry, ...operations],
    );
  }

  static List<JournalEntry> _changeOperationBalances(
    List<JournalEntry> accounts, {
    JournalEntry? previous,
    JournalEntry? next,
    bool restore = false,
  }) {
    for (final entry in [previous, next]) {
      if (entry == null) continue;
      if (accounts.any(
        (account) =>
            account['goal_deleted'] == true &&
            (account['id'] == entry['account_id'] ||
                account['id'] == entry['destination_id']),
      )) {
        throw LedgerInvalid.account;
      }
    }
    final delta = <int, int>{};
    if (previous != null) {
      for (final leg in _operationLegs(
        accounts,
        previous,
        allowArchived: true,
      ).entries) {
        delta[leg.key] = -leg.value;
      }
    }
    if (next != null) {
      final oldAccounts = previous == null
          ? const <Object?>{}
          : {previous['account_id'], previous['destination_id']};
      for (final leg in _operationLegs(
        accounts,
        next,
        allowArchived: restore,
        previouslyUsed: oldAccounts,
      ).entries) {
        delta.update(
          leg.key,
          (value) => value + leg.value,
          ifAbsent: () => leg.value,
        );
      }
    }
    final updated = [...accounts];
    for (final change in delta.entries) {
      _change(updated, change.key, change.value);
    }
    return updated;
  }

  static Map<int, int> _operationLegs(
    List<JournalEntry> accounts,
    JournalEntry entry, {
    bool allowArchived = false,
    Set<Object?> previouslyUsed = const {},
    Map<Object?, int>? accountIndexes,
  }) {
    bool unavailable(JournalEntry account) =>
        account['archived'] == true &&
        !allowArchived &&
        !previouslyUsed.contains(account['id']);
    int indexFor(Object? id) => accountIndexes == null
        ? _accountIndex(accounts, id)
        : accountIndexes[id] ?? (throw LedgerInvalid.account);
    final source = indexFor(entry['account_id']);
    final sourceRow = accounts[source];
    if (unavailable(sourceRow)) throw LedgerInvalid.account;
    final amount = _positive(entry['amount_minor']);
    final kind = entry['kind'];
    if (kind is! String) throw LedgerInvalid.operation;
    final category = entry['category'];
    if (category != null && !categoriesFor(kind).contains(category)) {
      throw LedgerInvalid.operation;
    }
    switch (kind) {
      case 'refund':
      case 'income':
      case 'debt_in':
      case 'debt_cost_in':
        return {source: amount};
      case 'expense':
      case 'debt_out':
      case 'debt_cost_out':
        return {source: -amount};
      case 'transfer':
      case 'exchange':
        final destination = indexFor(entry['destination_id']);
        final destinationRow = accounts[destination];
        if (destination == source ||
            unavailable(destinationRow) ||
            (sourceRow['currency'] == destinationRow['currency']) !=
                (kind == 'transfer')) {
          throw LedgerInvalid.account;
        }
        final received = kind == 'transfer'
            ? amount
            : _positive(entry['destination_amount_minor']);
        return {source: -amount, destination: received};
      default:
        throw LedgerInvalid.operation;
    }
  }

  Future<void> savePayment(
    PlannedPayment payment, {
    int? expectedRevision,
  }) => _write((snapshot) {
    final index = snapshot.payments.indexWhere((row) => row.id == payment.id);
    final current = index < 0 ? null : snapshot.payments[index];
    if (current?.revision != expectedRevision ||
        (current != null &&
            (current.subscription != null) != (payment.subscription != null)) ||
        payment.name.trim().isEmpty ||
        payment.anchorDay < 1 ||
        payment.anchorDay > 31 ||
        payment.intervalDays < 1 ||
        payment.intervalDays > 3650 ||
        (payment.reminderDays != null && payment.reminderDays! < 0) ||
        (payment.automatic &&
            (payment.variableAmount ||
                (current?.automatic != true && !canUsePlus))) ||
        payment.due != calendarDay(payment.due)) {
      throw LedgerInvalid.payment;
    }
    _positive(payment.amountMinor);
    final account =
        snapshot.accounts[_accountIndex(snapshot.accounts, payment.accountId)];
    if (account['archived'] == true && !payment.archived) {
      throw LedgerInvalid.account;
    }
    var subscription = payment.subscription;
    if (subscription != null) {
      final link = subscription.managementLink;
      final trial = subscription.trialEnds;
      if ((link != null && !SubscriptionDetails.validLink(link)) ||
          (trial != null && trial != calendarDay(trial)) ||
          (trial != null && !payment.archived && payment.due.isBefore(trial))) {
        throw LedgerInvalid.payment;
      }
      final currency = account['currency'] as String;
      final prices = [...?current?.subscription?.prices];
      if (prices.lastOrNull?.amountMinor != payment.amountMinor ||
          prices.lastOrNull?.currency != currency) {
        prices.add(
          SubscriptionPrice(
            DateTime.now().toUtc(),
            payment.amountMinor,
            currency,
          ),
        );
      }
      subscription = subscription.withPrices(prices);
    }
    final saved = payment.copyWith(
      revision: (current?.revision ?? -1) + 1,
      subscription: subscription,
    );
    final payments = [...snapshot.payments];
    if (index < 0) {
      payments.add(saved);
    } else {
      payments[index] = saved;
    }
    return snapshot.updated(payments: payments);
  });

  Future<void> recordDuePayments(DateTime now) async {
    if (!canUsePlus) return;
    final snapshot = await read();
    if (snapshot == null) return;
    final day = calendarDay(now);
    for (final payment in snapshot.payments.where(
      (item) => item.shouldRecordOn(day),
    )) {
      await resolvePayment(
        payment,
        PaymentAction.confirm,
        now: now,
        scheduled: true,
      );
    }
  }

  Future<void> resolvePayment(
    PlannedPayment expected,
    PaymentAction action, {
    int? amountMinor,
    DateTime? now,
    DateTime? postponeTo,
    bool scheduled = false,
  }) => _write((snapshot) {
    final index = snapshot.payments.indexWhere((row) => row.id == expected.id);
    if (index < 0) throw LedgerInvalid.payment;
    final payment = snapshot.payments[index];
    if (payment.revision != expected.revision ||
        payment.archived ||
        (payment.paused && action != PaymentAction.cancel)) {
      return snapshot;
    }
    final date = now ?? DateTime.now();
    final day = calendarDay(date);
    final account =
        snapshot.accounts[_accountIndex(snapshot.accounts, payment.accountId)];
    if (scheduled &&
        (!canUsePlus ||
            !payment.shouldRecordOn(day) ||
            action != PaymentAction.confirm ||
            amountMinor != null ||
            account['archived'] == true)) {
      return snapshot;
    }
    final payments = [...snapshot.payments];
    if (scheduled && (account['balance_minor'] as int) < payment.amountMinor) {
      if (payment.waitingForFunds) return snapshot;
      payments[index] = payment.copyWith(waitingForFunds: true);
      return snapshot.updated(payments: payments);
    }
    if (action == PaymentAction.postpone &&
        (postponeTo == null ||
            postponeTo != calendarDay(postponeTo) ||
            postponeTo.isBefore(day))) {
      throw LedgerInvalid.payment;
    }
    payments[index] = switch (action) {
      PaymentAction.confirm || PaymentAction.skip => payment.advance(),
      PaymentAction.postpone => payment.copyWith(
        due: postponeTo,
        revision: payment.revision + 1,
        waitingForFunds: false,
      ),
      PaymentAction.cancel => payment.copyWith(
        archived: true,
        revision: payment.revision + 1,
        waitingForFunds: false,
        cancelled: true,
      ),
    };
    final updated = snapshot.updated(payments: payments);
    if (action != PaymentAction.confirm) return updated;
    return _recordWithGoalAutomation(updated, {
      'client_id': 'payment/${payment.id}/${payment.revision}',
      'kind': 'expense',
      'account_id': payment.accountId,
      'amount_minor': amountMinor ?? payment.amountMinor,
      'occurred_at': date.toUtc().toIso8601String(),
      'note': payment.name,
      'planned_payment_id': payment.id,
      'payment_category': payment.category.name,
      if (scheduled) 'automatic': true,
      if (payment.notifyOnCompletion) 'show_completion': true,
    });
  });

  Future<void> saveDebt(
    Debt debt, {
    int? expectedRevision,
    bool recordFunding = false,
    DateTime? now,
  }) => _write((snapshot) {
    final debts = [...snapshot.debts];
    final index = debts.indexWhere((row) => row.id == debt.id);
    final current = index < 0 ? null : debts[index];
    _checkAmount(debt.originalMinor);
    _checkAmount(debt.duePrincipalMinor);
    _checkAmount(debt.dueCostsMinor);
    if (current?.revision != expectedRevision ||
        debt.name.trim().isEmpty ||
        debt.originalMinor <= 0 ||
        debt.outstandingMinor < 0 ||
        debt.outstandingMinor > debt.originalMinor ||
        debt.duePrincipalMinor < 0 ||
        debt.duePrincipalMinor > debt.outstandingMinor ||
        debt.dueCostsMinor < 0 ||
        (debt.due == null) !=
            (debt.duePrincipalMinor + debt.dueCostsMinor == 0) ||
        (debt.due != null && debt.due != calendarDay(debt.due!)) ||
        (current != null &&
            (current.moneyLent != debt.moneyLent ||
                current.currency != debt.currency ||
                current.outstandingMinor != debt.outstandingMinor)) ||
        (recordFunding &&
            (current != null || debt.outstandingMinor != debt.originalMinor))) {
      throw LedgerInvalid.debt;
    }
    _checkAmount(debt.duePrincipalMinor + debt.dueCostsMinor);
    _validateDebtAccount(snapshot, debt, allowArchived: debt.archived);
    final saved = debt.copyWith(
      schedule: current?.schedule.isNotEmpty == true ? current!.schedule : null,
      revision: (current?.revision ?? -1) + 1,
    );
    if (index < 0) {
      debts.add(saved);
    } else {
      debts[index] = saved;
    }
    final updated = snapshot.updated(debts: debts);
    if (!recordFunding) return updated;
    return _record(
      updated,
      _debtEntry(
        debt,
        'funding',
        debt.moneyLent ? 'debt_out' : 'debt_in',
        debt.originalMinor,
        now ?? DateTime.now(),
      ),
    );
  });

  Future<void> saveDebtSchedule(
    Debt expected,
    List<DebtInstallment> schedule,
  ) => _write((snapshot) {
    final debts = [...snapshot.debts];
    final index = debts.indexWhere((debt) => debt.id == expected.id);
    if (index < 0) throw LedgerInvalid.debt;
    final debt = debts[index];
    if (debt.revision != expected.revision ||
        schedule.length > 600 ||
        debt.archived) {
      throw LedgerInvalid.debt;
    }
    var scheduled = BigInt.zero;
    DateTime? previous;
    for (final installment in schedule) {
      if (installment.date != calendarDay(installment.date) ||
          (previous != null && !previous.isBefore(installment.date)) ||
          installment.principal < 0 ||
          installment.costs < 0 ||
          _checkAmount(installment.principal) +
                  _checkAmount(installment.costs) ==
              0) {
        throw LedgerInvalid.debt;
      }
      scheduled += BigInt.from(installment.principal);
      previous = installment.date;
    }
    if (scheduled > BigInt.from(debt.outstandingMinor)) {
      throw LedgerInvalid.debt;
    }
    debts[index] = debt.copyWith(
      schedule: List.unmodifiable(schedule),
      revision: debt.revision + 1,
    );
    return snapshot.updated(debts: debts);
  });

  Future<void> settleDebt(
    Debt expected, {
    required int principalMinor,
    required int interestMinor,
    required int feeMinor,
    DateTime? now,
  }) => _write((snapshot) {
    final debts = [...snapshot.debts];
    final index = debts.indexWhere((row) => row.id == expected.id);
    if (index < 0) throw LedgerInvalid.debt;
    final debt = debts[index];
    final cost = _checkAmount(interestMinor) + _checkAmount(feeMinor);
    if (debt.revision != expected.revision ||
        debt.archived ||
        principalMinor < 0 ||
        principalMinor > debt.outstandingMinor ||
        interestMinor < 0 ||
        feeMinor < 0 ||
        (principalMinor == 0 && cost == 0)) {
      throw LedgerInvalid.debt;
    }
    _checkAmount(principalMinor + cost);
    _validateDebtAccount(snapshot, debt);

    final duePrincipal = (debt.duePrincipalMinor - principalMinor).clamp(
      0,
      debt.duePrincipalMinor,
    );
    final dueCosts = (debt.dueCostsMinor - cost).clamp(0, debt.dueCostsMinor);
    debts[index] = debt.copyWith(
      outstandingMinor: debt.outstandingMinor - principalMinor,
      duePrincipalMinor: duePrincipal,
      dueCostsMinor: dueCosts,
      clearDue: duePrincipal == 0 && dueCosts == 0,
      schedule: debt.schedule.isEmpty
          ? null
          : applyDebtPayment(debt.schedule, principalMinor, cost),
      revision: debt.revision + 1,
    );
    final date = now ?? DateTime.now();
    var updated = snapshot.updated(debts: debts);
    if (principalMinor > 0) {
      updated = _record(
        updated,
        _debtEntry(
          debt,
          'principal',
          debt.moneyLent ? 'debt_in' : 'debt_out',
          principalMinor,
          date,
        ),
      );
    }
    if (cost > 0) {
      updated = _record(updated, {
        ..._debtEntry(
          debt,
          'cost',
          debt.moneyLent ? 'debt_cost_in' : 'debt_cost_out',
          cost,
          date,
        ),
        'interest_minor': interestMinor,
        'fee_minor': feeMinor,
      });
    }
    return updated;
  });

  static JournalEntry _debtEntry(
    Debt debt,
    String part,
    String kind,
    int amount,
    DateTime date,
  ) => {
    'client_id': 'debt/${debt.id}/${debt.revision}/$part',
    'kind': kind,
    'account_id': debt.accountId,
    'amount_minor': amount,
    'occurred_at': date.toUtc().toIso8601String(),
    'note': debt.name,
    'debt_id': debt.id,
  };

  static void _validateDebtAccount(
    LedgerSnapshot snapshot,
    Debt debt, {
    bool allowArchived = false,
  }) {
    final row =
        snapshot.accounts[_accountIndex(snapshot.accounts, debt.accountId)];
    if (row['currency'] != debt.currency ||
        (row['archived'] == true && !allowArchived)) {
      throw LedgerInvalid.account;
    }
  }

  static int _accountIndex(List<JournalEntry> accounts, Object? id) {
    final index = accounts.indexWhere((row) => row['id'] == id);
    if (index == -1) throw LedgerInvalid.account;
    return index;
  }

  static int _positive(Object? value) {
    if (value is! int || value <= 0) throw LedgerInvalid.operation;
    return _checkAmount(value);
  }

  static int _checkAmount(int amount) {
    if (amount.abs() > _amountLimit) throw LedgerInvalid.limit;
    return amount;
  }

  static void _change(List<JournalEntry> accounts, int index, int delta) {
    final row = accounts[index];
    accounts[index] = {
      ...row,
      'balance_minor': _checkAmount((row['balance_minor'] as int) + delta),
    };
  }
}
