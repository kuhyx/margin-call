/// High/low bars with a close line (port of PriceChart.tsx).
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class PriceChart extends StatelessWidget {
  const PriceChart({required this.candles, this.height = 180, super.key});
  final List<Candle> candles;

  /// Fixed height; null fills the space it is given.
  final double? height;

  @override
  Widget build(BuildContext context) {
    if (candles.length < 2) {
      return SizedBox(
        height: height,
        child: const Center(child: Hint('Waiting for trades…')),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final up = candles.last.close >= candles.first.close;
    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size.infinite,
        painter: ChartPainter(
          candles,
          line: up
              ? Theme.of(context).extension<AppStatusColors>()!.success
              : scheme.error,
          muted: scheme.onSurfaceVariant,
          grid: scheme.outline,
          labels: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }
}

class ChartPainter extends CustomPainter {
  ChartPainter(
    this.candles, {
    required this.line,
    required this.muted,
    required this.grid,
    this.labels,
  });
  final List<Candle> candles;
  final Color line;
  final Color muted;
  final Color grid;

  /// The theme's text style, which carries its font.
  final TextStyle? labels;

  static const _pad = 52.0;

  @override
  void paint(Canvas canvas, Size size) {
    final lo = candles.map((c) => c.low).reduce(math.min);
    final hi = candles.map((c) => c.high).reduce(math.max);
    var span = hi - lo;
    if (span == 0) span = hi.abs() * 0.01;
    if (span == 0) span = 1;
    final w = size.width;
    final h = size.height;
    double x(int i) => _pad + i / (candles.length - 1) * (w - _pad - 4);
    double y(double v) => 6 + (1 - (v - lo) / span) * (h - 18);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final t in [lo, lo + span / 2, hi]) {
      canvas.drawLine(Offset(_pad, y(t)), Offset(w, y(t)), gridPaint);
      TextPainter(
          text: TextSpan(
            text: px(t),
            style: (labels ?? const TextStyle()).copyWith(
              color: muted,
              fontSize: AppTextSize.caption,
            ),
          ),
          textDirection: TextDirection.ltr,
        )
        ..layout()
        ..paint(canvas, Offset(0, y(t) - 8));
    }
    final wick = Paint()
      ..color = muted
      ..strokeWidth = 1;
    final path = Path();
    for (var i = 0; i < candles.length; i++) {
      final c = candles[i];
      canvas.drawLine(Offset(x(i), y(c.high)), Offset(x(i), y(c.low)), wick);
      if (i == 0) {
        path.moveTo(x(i), y(c.close));
      } else {
        path.lineTo(x(i), y(c.close));
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(ChartPainter old) =>
      old.candles != candles || old.line != line;
}
