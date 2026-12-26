import 'package:material_ui/material_ui.dart';

import '../models.dart';

/// Where a reading sits on its instrument scale, with the rule thresholds notched in.
class ScaleStrip extends StatelessWidget {
  const ScaleStrip({super.key, required this.sensor, required this.value, this.thresholds = const []});
  final SensorKind sensor;
  final double? value;
  final List<double> thresholds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value ?? sensor.scaleMin),
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      builder: (context, shown, _) => CustomPaint(
        size: const Size(double.infinity, 18),
        painter: _StripPainter(
          sensor,
          value == null ? null : shown,
          thresholds,
          sensor.color(theme.brightness),
          theme.colorScheme.outlineVariant,
          theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.sensor, this.value, this.thresholds, this.color, this.tick, this.mark);
  final SensorKind sensor;
  final double? value;
  final List<double> thresholds;
  final Color color, tick, mark;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double v) => ((v - sensor.scaleMin) / (sensor.scaleMax - sensor.scaleMin)).clamp(0.0, 1.0) * size.width;
    final line = Paint()..strokeWidth = 1;
    for (var i = 0; i <= 40; i++) {
      final at = i * size.width / 40;
      canvas.drawLine(Offset(at, size.height), Offset(at, size.height - (i % 10 == 0 ? 8 : 4)), line..color = tick);
    }
    if (value != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 3, x(value!), 6), const Radius.circular(3)),
        Paint()..color = color,
      );
      canvas.drawRect(Rect.fromLTWH(x(value!) - 1.5, 0, 3, 12), Paint()..color = color);
    }
    for (final t in thresholds) {
      canvas.drawPath(
        Path()
          ..moveTo(x(t), 11)
          ..lineTo(x(t) - 4, size.height)
          ..lineTo(x(t) + 4, size.height)
          ..close(),
        Paint()..color = mark,
      );
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.value != value || old.color != color || old.thresholds.toString() != thresholds.toString();
}
