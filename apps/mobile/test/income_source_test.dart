import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/income_source.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'income stays expected until it is recorded at the actual amount',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('snap-income-');
      final key = await AesGcm.with256bits().newSecretKey();
      final journal = OfflineJournal.open(
        '${directory.path}/income.db',
        key,
        factory: databaseFactoryFfi,
      );
      final ledger = LocalLedger(() async => journal);
      addTearDown(() async {
        ledger.dispose();
        await journal.close();
        await directory.delete(recursive: true);
      });
      await ledger.createAccount({
        'id': 'account',
        'currency': 'EUR',
        'opening_minor': 100,
      });
      final salary = IncomeSource(
        id: 'salary',
        name: 'Salary',
        accountId: 'account',
        amountMinor: 12500,
        kind: IncomeKind.salary,
        period: IncomePeriod.monthly,
        due: DateTime.utc(2027, 1, 31),
        anchorDay: 31,
      );
      expect(salary.nextAfter(salary.due!), DateTime.utc(2027, 2, 28));
      expect(
        salary.nextAfter(DateTime.utc(2027, 2, 28)),
        DateTime.utc(2027, 3, 31),
      );
      await ledger.saveIncomeSource(salary);
      final advance = IncomeSource(
        id: 'advance',
        name: 'Advance',
        accountId: 'account',
        amountMinor: 3000,
        kind: IncomeKind.advance,
        period: IncomePeriod.twiceMonthly,
        salaryId: salary.id,
        due: DateTime.utc(2027, 1, 15),
        anchorDay: 15,
        secondDay: 31,
        automatic: true,
      );
      await expectLater(
        ledger.saveIncomeSource(advance),
        throwsA(LedgerInvalid.income),
      );
      var plus = true;
      ledger.bindPlusAccess(() => plus);
      await ledger.saveIncomeSource(advance);
      final before = (await ledger.read())!;
      expect(before.accounts.single['balance_minor'], 100);
      expect(before.operations, isEmpty);
      expect(before.incomeSources.last.salaryId, 'salary');

      plus = false;
      await ledger.recordDueIncome(DateTime.utc(2027, 1, 15));
      expect((await ledger.read())!.operations, isEmpty);
      plus = true;
      await ledger.recordDueIncome(DateTime.utc(2027, 1, 15));
      await ledger.recordDueIncome(DateTime.utc(2027, 1, 15));
      expect((await ledger.read())!.accounts.single['balance_minor'], 3100);
      expect(
        (await ledger.read())!.incomeSources.last.due,
        DateTime.utc(2027, 1, 31),
      );

      await ledger.resolveIncome(
        salary,
        postponeTo: DateTime.utc(2027, 2, 1),
        now: DateTime.utc(2027, 1, 31),
      );
      await ledger.resolveIncome(salary, receivedMinor: 12000);
      final postponed = (await ledger.read())!.incomeSources.first;
      expect(postponed.due, DateTime.utc(2027, 2, 1));
      expect((await ledger.read())!.operations, hasLength(1));

      await ledger.resolveIncome(
        postponed,
        receivedMinor: 12000,
        now: DateTime.utc(2027, 2, 1),
      );
      await ledger.resolveIncome(
        postponed,
        receivedMinor: 12000,
        now: DateTime.utc(2027, 2, 1),
      );
      final received = (await ledger.read())!;
      expect(received.accounts.single['balance_minor'], 15100);
      expect(
        received.operations.first,
        containsPair('income_source_id', 'salary'),
      );
      expect(received.operations, hasLength(2));
      await ledger.resolveIncome(received.incomeSources.first);
      expect((await ledger.read())!.operations, hasLength(2));
    },
  );
}
