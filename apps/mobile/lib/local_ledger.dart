import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'offline_journal.dart';

enum LedgerInvalid implements Exception { account, operation, limit }

class LocalLedger extends ChangeNotifier {
  LocalLedger(this._journal);

  final Future<OfflineJournal> Function() _journal;
  static const _amountLimit = 1000000000000000;

  Future<LedgerSnapshot?> read() async => (await _journal()).deviceLedger();

  Future<void> _write(
    LedgerSnapshot Function(List<JournalEntry>, List<JournalEntry>) update,
  ) async {
    await (await _journal()).updateDeviceLedger((current) {
      final accounts = current?.accounts ?? [];
      final operations = current?.operations ?? [];
      final next = update(accounts, operations);
      return identical(accounts, next.accounts) &&
              identical(operations, next.operations)
          ? current ?? next
          : next;
    });
    notifyListeners();
  }

  Future<void> createAccount(JournalEntry entry) =>
      _write((accounts, operations) {
        final opening = entry['opening_minor'] as int;
        final id = entry['id'] as String;
        if (accounts.any((row) => row['id'] == id)) {
          throw LedgerInvalid.account;
        }
        return _snapshot([
          ...accounts,
          {...entry, 'balance_minor': _checkAmount(opening)},
        ], operations);
      });

  Future<void> updateAccount(String id, JournalEntry settings) =>
      _write((accounts, operations) {
        final index = _accountIndex(accounts, id);
        final updated = [...accounts];
        final row = accounts[index];
        updated[index] = {
          ...row,
          for (final field in [
            'name',
            'account_type',
            'archived',
            'include_in_balance',
            'include_in_budget',
            'goal_target_minor',
          ])
            if (settings.containsKey(field)) field: settings[field],
        };
        return _snapshot(updated, operations);
      });

  Future<void> record(JournalEntry entry) => _write((accounts, operations) {
    final existing = operations
        .where((operation) => operation['client_id'] == entry['client_id'])
        .firstOrNull;
    if (existing != null) {
      if (jsonEncode(existing) != jsonEncode(entry)) {
        throw LedgerInvalid.operation;
      }
      return _snapshot(accounts, operations);
    }

    final source = _accountIndex(accounts, entry['account_id']);
    final sourceRow = accounts[source];
    if (sourceRow['archived'] == true) throw LedgerInvalid.account;
    final amount = _positive(entry['amount_minor']);
    final kind = entry['kind'];
    final updated = [...accounts];
    switch (kind) {
      case 'income':
        _change(updated, source, amount);
      case 'expense':
        _change(updated, source, -amount);
      case 'transfer':
      case 'exchange':
        final destination = _accountIndex(accounts, entry['destination_id']);
        final destinationRow = accounts[destination];
        if (destination == source ||
            destinationRow['archived'] == true ||
            (sourceRow['currency'] == destinationRow['currency']) !=
                (kind == 'transfer')) {
          throw LedgerInvalid.account;
        }
        final received = kind == 'transfer'
            ? amount
            : _positive(entry['destination_amount_minor']);
        _change(updated, source, -amount);
        _change(updated, destination, received);
      default:
        throw LedgerInvalid.operation;
    }

    return _snapshot(updated, [entry, ...operations]);
  });

  static LedgerSnapshot _snapshot(
    List<JournalEntry> accounts,
    List<JournalEntry> operations,
  ) => LedgerSnapshot(
    accounts: accounts,
    operations: operations,
    syncedAt: DateTime.now(),
  );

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
