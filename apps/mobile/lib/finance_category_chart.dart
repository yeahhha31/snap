import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

String categoryLabel(String key, AppLocalizations text) =>
    key.startsWith('payment/')
    ? text.paymentCategoryLabel(key.substring('payment/'.length))
    : text.ledgerCategoryLabel(key);

class CategoryRing extends CustomPainter {
  const CategoryRing({
    required this.fractions,
    required this.colors,
    required this.surface,
    required this.selected,
  });

  final List<double> fractions;
  final List<Color> colors;
  final Color surface;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final arc = (Offset.zero & size).deflate(15);
    var angle = -math.pi / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 19;
    for (final (index, fraction) in fractions.indexed) {
      final sweep = fraction * math.pi * 2;
      final gap = fractions.length == 1 ? 0.0 : math.min(sweep * 0.24, 0.035);
      paint.color = selected < 0 || selected == index
          ? colors[index]
          : Color.lerp(colors[index], surface, 0.62)!;
      canvas.drawArc(arc, angle + gap / 2, sweep - gap, false, paint);
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(CategoryRing oldDelegate) =>
      selected != oldDelegate.selected ||
      surface != oldDelegate.surface ||
      !listEquals(colors, oldDelegate.colors) ||
      !listEquals(fractions, oldDelegate.fractions);
}
