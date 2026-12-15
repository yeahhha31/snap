import 'package:material_ui/material_ui.dart';

import 'finance_page.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';

Future<bool?> openLocalFinanceEditor(
  BuildContext context,
  LocalLedger ledger, {
  List<JournalEntry> accounts = const [],
  bool account = false,
  JournalEntry? existing,
  String kind = 'expense',
  String? destination,
  bool goal = false,
  JournalEntry? operationDraft,
  bool editOperation = false,
  bool quickEntry = false,
  bool hideGoalAmounts = false,
}) => Navigator.of(context).push<bool>(
  MaterialPageRoute(
    builder: (_) => FinanceEditor(
      createAccount: ledger.createAccount,
      updateAccount: ledger.updateAccount,
      record: editOperation
          ? (entry) => ledger.editOperation(operationDraft!, entry)
          : ledger.record,
      operationDraft: operationDraft,
      editOperation: editOperation,
      accounts: accounts,
      account: account,
      existing: existing,
      initialKind: kind,
      initialDestination: destination,
      goal: goal,
      allowNote: true,
      allowCategory: !quickEntry,
      quickEntry: quickEntry,
      hideGoalAmounts: hideGoalAmounts,
    ),
  ),
);
