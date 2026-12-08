import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'offline_journal.dart';
import 'planned_payment.dart';

enum LedgerInvalid implements Exception { account, operation, limit, payment }

class LocalLedger extends ChangeNotifier {
  LocalLedger(this._journal);

  final Future<OfflineJournal> Function() _journal;
  static const _amountLimit = 1000000000000000;

  Future<LedgerSnapshot?> read() async => (await _journal()).deviceLedger();

  Future<void> _write(LedgerSnapshot Function(LedgerSnapshot) update) async {
    await (await _journal()).updateDeviceLedger((current) {
      return update(
        current ??
            LedgerSnapshot(
              accounts: [],
              operations: [],
              syncedAt: DateTime.now(),
            ),
      );
    });
    notifyListeners();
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
        return snapshot.updated(accounts: updated);
      });

  Future<void> record(JournalEntry entry) =>
      _write((snapshot) => _record(snapshot, entry));

  LedgerSnapshot _record(LedgerSnapshot snapshot, JournalEntry entry) {
    final accounts = snapshot.accounts;
    final operations = snapshot.operations;
    final existing = operations
        .where((operation) => operation['client_id'] == entry['client_id'])
        .firstOrNull;
    if (existing != null) {
      if (jsonEncode(existing) != jsonEncode(entry)) {
        throw LedgerInvalid.operation;
      }
      return snapshot;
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

    return snapshot.updated(
      accounts: updated,
      operations: [entry, ...operations],
    );
  }

  Future<void> savePayment(
    PlannedPayment payment, {
    int? expectedRevision,
  }) => _write((snapshot) {
    final index = snapshot.payments.indexWhere((row) => row.id == payment.id);
    final current = index < 0 ? null : snapshot.payments[index];
    if (current?.revision != expectedRevision ||
        payment.name.trim().isEmpty ||
        payment.anchorDay < 1 ||
        payment.anchorDay > 31 ||
        payment.intervalDays < 1 ||
        payment.intervalDays > 3650 ||
        payment.due != calendarDay(payment.due)) {
      throw LedgerInvalid.payment;
    }
    _positive(payment.amountMinor);
    final account =
        snapshot.accounts[_accountIndex(snapshot.accounts, payment.accountId)];
    if (account['archived'] == true && !payment.archived) {
      throw LedgerInvalid.account;
    }
    final saved = payment.copyWith(revision: (current?.revision ?? -1) + 1);
    final payments = [...snapshot.payments];
    if (index < 0) {
      payments.add(saved);
    } else {
      payments[index] = saved;
    }
    return snapshot.updated(payments: payments);
  });

  Future<void> resolvePayment(
    PlannedPayment expected,
    PaymentAction action, {
    int? amountMinor,
    DateTime? now,
  }) => _write((snapshot) {
    final index = snapshot.payments.indexWhere((row) => row.id == expected.id);
    if (index < 0) throw LedgerInvalid.payment;
    final payment = snapshot.payments[index];
    if (payment.revision != expected.revision ||
        payment.archived ||
        payment.paused) {
      return snapshot;
    }
    final payments = [...snapshot.payments]..[index] = payment.advance();
    final scheduled = snapshot.updated(payments: payments);
    if (action == PaymentAction.skip) return scheduled;
    return _record(scheduled, {
      'client_id': 'payment/${payment.id}/${payment.revision}',
      'kind': 'expense',
      'account_id': payment.accountId,
      'amount_minor': amountMinor ?? payment.amountMinor,
      'occurred_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'note': payment.name,
      'planned_payment_id': payment.id,
      'payment_category': payment.category.name,
    });
  });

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
