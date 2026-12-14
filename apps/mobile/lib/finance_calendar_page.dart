import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'finance_calendar.dart';
import 'finance_empty_state.dart';
import 'finance_page.dart';
import 'money.dart';
import 'history_view.dart';
import 'l10n/app_localizations.dart';
import 'local_ledger.dart';
import 'offline_journal.dart';
import 'planned_payment.dart';

enum _View { day, week, month, upcoming }

class FinanceCalendarPage extends StatefulWidget {
  const FinanceCalendarPage({
    super.key,
    required this.ledger,
    required this.hideAmounts,
  });

  final LocalLedger ledger;
  final bool hideAmounts;

  @override
  State<FinanceCalendarPage> createState() => _FinanceCalendarPageState();
}

class _FinanceCalendarPageState extends State<FinanceCalendarPage> {
  late Future<LedgerSnapshot?> _data = widget.ledger.read();
  _View _view = _View.month;
  DateTime _selected = calendarDay(DateTime.now());

  @override
  void initState() {
    super.initState();
    widget.ledger.addListener(_reload);
  }

  @override
  void dispose() {
    widget.ledger.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    final data = widget.ledger.read();
    setState(() {
      _data = data;
    });
  }

  (DateTime, DateTime) _range() {
    final week = _selected.subtract(Duration(days: _selected.weekday - 1));
    return switch (_view) {
      _View.day => (_selected, _selected),
      _View.week => (week, week.add(const Duration(days: 6))),
      _View.month => (
        DateTime.utc(_selected.year, _selected.month),
        DateTime.utc(_selected.year, _selected.month + 1, 0),
      ),
      _View.upcoming => (_selected, _selected.add(const Duration(days: 29))),
    };
  }

  void _move(int direction) => setState(() {
    _selected = switch (_view) {
      _View.day => _selected.add(Duration(days: direction)),
      _View.week => _selected.add(Duration(days: 7 * direction)),
      _View.month => DateTime.utc(_selected.year, _selected.month + direction),
      _View.upcoming => _selected.add(Duration(days: 30 * direction)),
    };
  });

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final (from, through) = _range();
    return Scaffold(
      appBar: AppBar(title: Text(text.financeCalendarTitle)),
      body: SafeArea(
        child: FutureBuilder(
          future: _data,
          builder: (context, result) {
            if (result.hasError) {
              return Center(
                child: TextButton(
                  onPressed: _reload,
                  child: Text(text.financeRefresh),
                ),
              );
            }
            if (result.connectionState == ConnectionState.waiting &&
                !result.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final snapshot = result.data;
            final days = <DateTime, List<CalendarEvent>>{};
            if (snapshot != null) {
              for (final event in financeCalendar(snapshot, from, through)) {
                if (_view == _View.upcoming &&
                    event.kind == CalendarEventKind.actual) {
                  continue;
                }
                (days[event.day] ??= []).add(event);
              }
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (view, title) in [
                      (_View.day, text.financeCalendarDay),
                      (_View.week, text.financeCalendarWeek),
                      (_View.month, text.financeCalendarMonth),
                      (_View.upcoming, text.overviewUpcoming),
                    ])
                      ChoiceChip(
                        label: Text(title),
                        selected: _view == view,
                        onSelected: (_) => setState(() {
                          _view = view;
                          if (view == _View.upcoming) {
                            _selected = calendarDay(DateTime.now());
                          }
                        }),
                      ),
                  ],
                ),
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      tooltip: text.financeCalendarPrevious,
                      onPressed: () => _move(-1),
                    ),
                    Expanded(
                      child: Text(
                        from == through
                            ? dates.format(from)
                            : _view == _View.month
                            ? DateFormat.yMMMM(locale).format(from)
                            : '${dates.format(from)} – ${dates.format(through)}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      tooltip: text.financeCalendarNext,
                      onPressed: () => _move(1),
                    ),
                  ],
                ),
                if (days.isEmpty)
                  FinanceEmptyState(
                    icon: Icons.calendar_today_outlined,
                    title: text.financeCalendarEmpty,
                    description: text.financeCalendarChoose,
                    actionLabel: text.financeCalendarToday,
                    onAction: () =>
                        setState(() => _selected = calendarDay(DateTime.now())),
                  ),
                for (final day in days.entries)
                  Card(
                    child: Column(
                      children: [
                        ListTile(title: Text(dates.format(day.key))),
                        for (final event in day.value)
                          ListTile(
                            leading: Icon(switch (event.kind) {
                              CalendarEventKind.goal => Icons.savings_outlined,
                              CalendarEventKind.actual =>
                                Icons.check_circle_outline,
                              CalendarEventKind.income => Icons.south_west,
                              CalendarEventKind.subscription =>
                                Icons.subscriptions_outlined,
                              CalendarEventKind.trial =>
                                Icons.notifications_none,
                              CalendarEventKind.debt =>
                                Icons.request_quote_outlined,
                              CalendarEventKind.payment =>
                                Icons.event_note_outlined,
                            }),
                            title: Text(
                              event.name ??
                                  historyKindName(
                                    event.operationKind ?? '',
                                    text,
                                  ),
                            ),
                            subtitle: Text(switch (event.kind) {
                              CalendarEventKind.goal => text.goalDeadline,
                              CalendarEventKind.actual =>
                                text.financeCalendarActual,
                              CalendarEventKind.income => text.incomeAwaiting,
                              CalendarEventKind.subscription =>
                                text.subscriptionsRenewal,
                              CalendarEventKind.trial =>
                                text.subscriptionsTrialEnds,
                              CalendarEventKind.debt => text.debtsTitle,
                              CalendarEventKind.payment => text.plannedPayments,
                            }),
                            trailing: switch ((event.amount, event.currency)) {
                              (final BigInt amount, final String currency) =>
                                Text(
                                  widget.hideAmounts
                                      ? '•••• $currency'
                                      : formatExactMoney(
                                          amount,
                                          currency,
                                          locale,
                                        ),
                                ),
                              _ => null,
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
