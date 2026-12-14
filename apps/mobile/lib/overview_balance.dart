import 'package:material_ui/material_ui.dart';

import 'offline_journal.dart';
import 'theme.dart';

/// Balance movement attributable to posted operations on currently included
/// accounts. Currency series stay separate because no market rate is implied.
List<BigInt> overviewBalanceSeries({
  required Iterable<JournalEntry> includedAccounts,
  required Iterable<JournalEntry> operations,
  required String currency,
  required BigInt balance,
  required DateTime now,
  DateTime? start,
}) {
  final ids = {
    for (final account in includedAccounts)
      if (account['currency'] == currency) account['id'],
  };
  final first = start ?? DateTime(now.year, now.month);
  final firstDay = _calendarDay(first);
  final days = _calendarDay(now).difference(firstDay).inDays + 1;
  final changes = List.filled(days + 1, BigInt.zero);
  for (final operation in operations) {
    final date = DateTime.parse(operation['occurred_at'] as String).toLocal();
    if (date.isBefore(first) || date.isAfter(now)) continue;
    final day = _calendarDay(date).difference(firstDay).inDays + 1;
    final amount = BigInt.from(operation['amount_minor'] as int);
    final kind = operation['kind'];
    if (ids.contains(operation['account_id'])) {
      final incoming = const {
        'income',
        'refund',
        'debt_in',
        'debt_cost_in',
      }.contains(kind);
      changes[day] += incoming ? amount : -amount;
    }
    if (ids.contains(operation['destination_id'])) {
      changes[day] += kind == 'exchange'
          ? BigInt.from(operation['destination_amount_minor'] as int)
          : amount;
    }
  }
  final series = List.filled(changes.length, balance);
  for (var index = changes.length - 1; index > 0; index--) {
    series[index - 1] = series[index] - changes[index];
  }
  return series;
}

DateTime _calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

class OverviewBalanceChart extends StatelessWidget {
  const OverviewBalanceChart({
    super.key,
    required this.series,
    required this.label,
  });

  final List<BigInt> series;
  final String label;

  @override
  Widget build(BuildContext context) {
    final min = series.reduce((a, b) => a < b ? a : b);
    final max = series.reduce((a, b) => a > b ? a : b);
    final spread = (max - min).toDouble();
    if (spread == 0) return const SizedBox.shrink();
    final values = [
      for (final value in series) (value - min).toDouble() / spread,
    ];
    return Semantics(
      image: true,
      label: label,
      child: CustomPaint(
        size: const Size(double.infinity, 110),
        painter: _OverviewLine(values, Theme.of(context).colorScheme.onSurface),
      ),
    );
  }
}

class _OverviewLine extends CustomPainter {
  _OverviewLine(this.values, this.color);

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = (size.width - 12) / (values.length - 1);
    double y(double value) => (1 - value) * (size.height - 16) + 8;
    final path = Path()..moveTo(6, y(values.first));
    for (var i = 1; i < values.length; i++) {
      final left = 6 + (i - 1) * step;
      final right = 6 + i * step;
      final middle = (left + right) / 2;
      path.cubicTo(
        middle,
        y(values[i - 1]),
        middle,
        y(values[i]),
        right,
        y(values[i]),
      );
    }
    final fill = Path.from(path)
      ..lineTo(size.width - 6, size.height)
      ..lineTo(6, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.12), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = snapAccent
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.2,
    );
    canvas.drawCircle(
      Offset(size.width - 6, y(values.last)),
      3,
      Paint()..color = snapAccent,
    );
  }

  @override
  bool shouldRepaint(_OverviewLine oldDelegate) =>
      oldDelegate.values != values || oldDelegate.color != color;
}
