part of 'local_ledger.dart';

extension LocalIncome on LocalLedger {
  Future<void> saveIncomeSource(IncomeSource source, {int? expectedRevision}) =>
      _write((snapshot) {
        final sources = [...snapshot.incomeSources];
        final index = sources.indexWhere((item) => item.id == source.id);
        final current = index < 0 ? null : sources[index];
        final salary = sources
            .where((item) => item.id == source.salaryId)
            .firstOrNull;
        final account =
            snapshot.accounts[LocalLedger._accountIndex(
              snapshot.accounts,
              source.accountId,
            )];
        if (current?.revision != expectedRevision ||
            source.id.isEmpty ||
            source.name.trim().isEmpty ||
            (account['archived'] == true && !source.archived) ||
            (source.due != null && calendarDay(source.due!) != source.due) ||
            source.anchorDay < 1 ||
            source.anchorDay > 31 ||
            source.secondDay < 1 ||
            source.secondDay > 31 ||
            (source.period == IncomePeriod.twiceMonthly &&
                source.anchorDay == source.secondDay) ||
            source.intervalDays < 1 ||
            source.intervalDays > 3650 ||
            (source.automatic && current?.automatic != true && !canUsePlus) ||
            (source.salaryId != null &&
                (source.kind != IncomeKind.advance ||
                    salary?.kind != IncomeKind.salary ||
                    salary?.id == source.id)) ||
            (source.kind != IncomeKind.salary &&
                sources.any((item) => item.salaryId == source.id))) {
          throw LedgerInvalid.income;
        }
        LocalLedger._positive(source.amountMinor);
        final revised = source.revised(
          source.due,
          (current?.revision ?? -1) + 1,
        );
        if (index < 0) {
          sources.add(revised);
        } else {
          sources[index] = revised;
        }
        return snapshot.updated(incomeSources: sources);
      });

  Future<void> recordDueIncome(DateTime now) async {
    if (!canUsePlus) return;
    final snapshot = await read();
    if (snapshot == null) return;
    final today = calendarDay(now);
    final active = {
      for (final account in snapshot.accounts)
        if (account['archived'] != true) account['id'],
    };
    for (final source in snapshot.incomeSources) {
      if (!source.archived &&
          source.automatic &&
          source.due == today &&
          active.contains(source.accountId)) {
        await resolveIncome(
          source,
          receivedMinor: source.amountMinor,
          now: now,
          scheduled: true,
        );
      }
    }
  }

  Future<void> resolveIncome(
    IncomeSource expected, {
    int? receivedMinor,
    DateTime? postponeTo,
    DateTime? now,
    bool scheduled = false,
  }) => _write((snapshot) {
    final sources = [...snapshot.incomeSources];
    final index = sources.indexWhere((item) => item.id == expected.id);
    if (index < 0) throw LedgerInvalid.income;
    final source = sources[index];
    if (source.revision != expected.revision || source.archived) {
      return snapshot;
    }
    final date = now ?? DateTime.now();
    final today = calendarDay(date);
    if (scheduled &&
        (!canUsePlus ||
            !source.automatic ||
            source.due != today ||
            receivedMinor != source.amountMinor)) {
      return snapshot;
    }
    if (receivedMinor != null && postponeTo != null ||
        (postponeTo != null &&
            (postponeTo != calendarDay(postponeTo) ||
                postponeTo.isBefore(today))) ||
        (receivedMinor == null && postponeTo == null && source.due == null)) {
      throw LedgerInvalid.income;
    }
    final due = postponeTo ?? source.nextAfter(source.due ?? today);
    sources[index] = source.revised(due, source.revision + 1);
    final updated = snapshot.updated(incomeSources: sources);
    if (receivedMinor == null) return updated;
    return _recordWithGoalAutomation(updated, {
      'client_id': 'income/${source.id}/${source.revision}',
      'kind': 'income',
      'income_source_id': source.id,
      'category': source.category,
      'name': source.name,
      'occurred_at': date.toUtc().toIso8601String(),
      'account_id': source.accountId,
      'amount_minor': LocalLedger._positive(receivedMinor),
    });
  });
}
