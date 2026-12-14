part of 'local_ledger.dart';

class _MergeConflict implements Exception {
  const _MergeConflict();
}

T _mergeValue<T>(T base, T local, T remote) {
  final same = LocalLedger._sameEntry;
  if (same(local, remote) || same(base, remote)) return local;
  if (same(base, local)) return remote;
  throw const _MergeConflict();
}

Map<String, JournalEntry> _indexRows(Iterable<JournalEntry> rows, String key) {
  final indexed = <String, JournalEntry>{};
  for (final row in rows) {
    final id = row[key];
    if (id is! String || id.isEmpty || indexed.containsKey(id)) {
      throw const _MergeConflict();
    }
    indexed[id] = row;
  }
  return indexed;
}

List<JournalEntry> _mergeRows(
  Iterable<JournalEntry> base,
  Iterable<JournalEntry> local,
  Iterable<JournalEntry> remote, {
  String key = 'id',
  JournalEntry? Function(JournalEntry?, JournalEntry?, JournalEntry?)? mergeRow,
}) {
  final before = _indexRows(base, key);
  final here = _indexRows(local, key);
  final there = _indexRows(remote, key);
  return [
    for (final id in {...here.keys, ...there.keys, ...before.keys})
      if ((mergeRow ?? _mergeValue)(before[id], here[id], there[id])
          case final JournalEntry row)
        row,
  ];
}

Iterable<JournalEntry> _accountProperties(LedgerSnapshot snapshot) sync* {
  for (final row in snapshot.accounts) {
    yield {...row}..remove('balance_minor');
  }
}

JournalEntry? _mergeAccount(
  JournalEntry? base,
  JournalEntry? local,
  JournalEntry? remote,
) {
  if (base == null || local == null || remote == null) {
    return _mergeValue(base, local, remote);
  }
  const missing = Object();
  Object? value(JournalEntry row, String key) =>
      row.containsKey(key) ? row[key] : missing;
  return {
    for (final key in {...local.keys, ...remote.keys, ...base.keys})
      if (_mergeValue(value(base, key), value(local, key), value(remote, key))
          case final merged when !identical(merged, missing))
        key: merged,
  };
}

// A scheduled item and its postings are one unit. In particular, skipping
// and confirming the same occurrence can produce identical next dates.
Map<String, JournalEntry> _postingGroups(
  LedgerSnapshot snapshot,
  Iterable<JournalEntry> items,
  String relation,
) {
  final groups = _indexRows(
    items.map(
      (item) => {
        'id': item['id'],
        'item': item,
        'postings': <String, JournalEntry>{},
      },
    ),
    'id',
  );
  for (final operation in snapshot.operations) {
    final id = operation[relation];
    if (id == null) continue;
    final group = groups[id];
    if (group == null) throw const _MergeConflict();
    (group['postings'] as Map<String, JournalEntry>)[operation['client_id']
            as String] =
        operation;
  }
  return groups;
}

void _verifyIndependentPostings(
  LedgerSnapshot base,
  LedgerSnapshot local,
  LedgerSnapshot remote,
  String relation,
  Iterable<JournalEntry> Function(LedgerSnapshot) items,
) {
  final before = _postingGroups(base, items(base), relation);
  final here = _postingGroups(local, items(local), relation);
  final there = _postingGroups(remote, items(remote), relation);
  for (final id in {...before.keys, ...here.keys, ...there.keys}) {
    _mergeValue(before[id], here[id], there[id]);
  }
}

List<JournalEntry> _recalculateBalances(
  List<JournalEntry> accounts,
  List<JournalEntry> operations,
) {
  final indexes = <Object?, int>{
    for (final (index, row) in accounts.indexed) row['id']: index,
  };
  final balances = [
    for (final row in accounts)
      BigInt.from(LocalLedger._checkAmount(row['opening_minor'] as int)),
  ];
  final byId = _indexRows(operations, 'client_id');
  final refunded = <String, BigInt>{};
  for (final operation in operations) {
    for (final leg in LocalLedger._operationLegs(
      accounts,
      operation,
      allowArchived: true,
      accountIndexes: indexes,
    ).entries) {
      balances[leg.key] += BigInt.from(leg.value);
    }
    if (operation['kind'] != 'refund') continue;
    final id = operation['refund_of'] as String;
    final purchase = byId[id];
    if (purchase == null ||
        purchase['kind'] != 'expense' ||
        purchase['account_id'] != operation['account_id'] ||
        DateTime.parse(operation['occurred_at'] as String)
            .isBefore(DateTime.parse(purchase['occurred_at'] as String))) {
      throw const _MergeConflict();
    }
    final total =
        (refunded[id] ?? BigInt.zero) +
        BigInt.from(operation['amount_minor'] as int);
    if (total > BigInt.from(purchase['amount_minor'] as int)) {
      throw const _MergeConflict();
    }
    refunded[id] = total;
  }
  final limit = BigInt.from(LocalLedger._amountLimit);
  return [
    for (final (index, row) in accounts.indexed)
      if (balances[index].abs() <= limit &&
          (row['goal_deleted'] != true || balances[index] == BigInt.zero))
        {...row, 'balance_minor': balances[index].toInt()}
      else
        throw const _MergeConflict(),
  ];
}

LedgerSnapshot? _mergeLedger(
  LedgerSnapshot base,
  LedgerSnapshot local,
  LedgerSnapshot remote,
) {
  try {
    for (final snapshot in [base, local, remote]) {
      final recomputed = _recalculateBalances(
        snapshot.accounts,
        snapshot.operations,
      );
      if (!LocalLedger._sameEntry(recomputed, snapshot.accounts)) return null;
    }
    Iterable<JournalEntry> payments(LedgerSnapshot snapshot) =>
        snapshot.payments.map((item) => item.toJson());
    Iterable<JournalEntry> debts(LedgerSnapshot snapshot) =>
        snapshot.debts.map((item) => item.toJson());

    _verifyIndependentPostings(
      base,
      local,
      remote,
      'planned_payment_id',
      payments,
    );
    _verifyIndependentPostings(base, local, remote, 'debt_id', debts);

    Iterable<JournalEntry> income(LedgerSnapshot snapshot) =>
        snapshot.incomeSources.map((item) => item.toJson());
    _verifyIndependentPostings(base, local, remote, 'income_source_id', income);
    final incomeMerged = _mergeRows(
      income(base),
      income(local),
      income(remote),
    ).map(IncomeSource.fromJson).toList();

    final operations = _mergeRows(
      base.operations,
      local.operations,
      remote.operations,
      key: 'client_id',
    );
    final accounts = _recalculateBalances(
      _mergeRows(
        _accountProperties(base),
        _accountProperties(local),
        _accountProperties(remote),
        mergeRow: _mergeAccount,
      ),
      operations,
    );
    final mergedAccounts = _indexRows(accounts, 'id');
    final mergedOperations = _indexRows(operations, 'client_id');
    final baseOperations = _indexRows(base.operations, 'client_id');
    for (final operation in operations) {
      final trigger = operation['goal_trigger'];
      if (trigger is! String ||
          baseOperations.containsKey(operation['client_id'])) {
        continue;
      }
      final synthetic =
          trigger.startsWith('daily/') || trigger.startsWith('before-salary/');
      final source = mergedAccounts[operation['account_id']];
      if ((!synthetic && !mergedOperations.containsKey(trigger)) ||
          (source?['balance_minor'] as int? ?? -1) < 0) {
        return null;
      }
    }
    final paymentsMerged = _mergeRows(
      payments(base),
      payments(local),
      payments(remote),
    ).map(PlannedPayment.fromJson).toList();
    final debtsMerged = _mergeRows(
      debts(base),
      debts(local),
      debts(remote),
    ).map(Debt.fromJson).toList();
    final byAccount = _indexRows(accounts, 'id');
    if (paymentsMerged.any((item) => !byAccount.containsKey(item.accountId)) ||
        debtsMerged.any(
          (item) => byAccount[item.accountId]?['currency'] != item.currency,
        )) {
      return null;
    }
    final incomeById = {for (final item in incomeMerged) item.id: item};
    if (incomeMerged.any(
      (item) =>
          !byAccount.containsKey(item.accountId) ||
          (item.salaryId != null &&
              incomeById[item.salaryId]?.kind != IncomeKind.salary),
    )) {
      return null;
    }
    return local.updated(
      accounts: accounts,
      operations: operations,
      payments: paymentsMerged,
      debts: debtsMerged,
      incomeSources: incomeMerged,
    );
  } on _MergeConflict {
    return null;
  } on LedgerInvalid {
    return null;
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}
