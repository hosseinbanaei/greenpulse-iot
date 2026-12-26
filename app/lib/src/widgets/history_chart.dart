import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';

/// Average line over a min–max envelope, with rule thresholds and a touch crosshair.
/// Gaps in the data are left as gaps rather than interpolated.
class HistoryChart extends StatefulWidget {
  const HistoryChart({
    super.key,
    required this.points,
    required this.color,
    required this.format,
    required this.window,
    this.thresholds = const [],
  });
  final List<HistoryPoint> points;
  final Color color;
  final String Function(double) format;
  final Duration window;
  final List<double> thresholds;

  @override
  State<HistoryChart> createState() => _HistoryChartState();
}

/// Room for the value labels, so lines never cross them.
const _gutter = 52.0;

class _HistoryChartState extends State<HistoryChart> {
  int? _selected;

  static String clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  String _label(DateTime t) => widget.window.inHours > 24 ? '${t.day}/${t.month} ${clock(t)}' : clock(t);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final points = widget.points;
    final selected = _selected != null && _selected! < points.length ? points[_selected!] : null;
    final end = DateTime.now();
    final start = end.subtract(widget.window);

    void pick(Offset position, double width) {
      final at =
          start.millisecondsSinceEpoch +
          ((position.dx - _gutter) / (width - _gutter)).clamp(0, 1) * widget.window.inMilliseconds;
      var best = 0;
      for (var i = 1; i < points.length; i++) {
        if ((points[i].at.millisecondsSinceEpoch - at).abs() < (points[best].at.millisecondsSinceEpoch - at).abs()) {
          best = i;
        }
      }
      setState(() => _selected = best);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          selected == null
              ? 'Line: average. Band: lowest to highest. Touch for values.'
              : '${_label(selected.at)}:  ${widget.format(selected.avg)}  (${widget.format(selected.min)} to ${widget.format(selected.max)})',
          style: theme.textTheme.bodySmall?.copyWith(fontFeatures: tabular),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) => Semantics(
            label: points.isEmpty
                ? 'No data'
                : 'History chart. Lowest ${widget.format(points.map((p) => p.min).reduce(math.min))}, highest ${widget.format(points.map((p) => p.max).reduce(math.max))}.',
            child: MouseRegion(
              onHover: (e) => pick(e.localPosition, box.maxWidth),
              onExit: (_) => setState(() => _selected = null),
              child: GestureDetector(
                onTapDown: (d) => pick(d.localPosition, box.maxWidth),
                onHorizontalDragUpdate: (d) => pick(d.localPosition, box.maxWidth),
                child: CustomPaint(
                  size: Size(box.maxWidth, 220),
                  painter: _ChartPainter(
                    points,
                    start,
                    widget.window,
                    widget.color,
                    widget.thresholds,
                    widget.format,
                    selected,
                    theme.colorScheme.outlineVariant,
                    theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, left: _gutter),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final f in [0.0, 0.5, 1.0])
                Text(_label(start.add(widget.window * f)), style: theme.textTheme.labelSmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(
    this.points,
    this.start,
    this.window,
    this.color,
    this.thresholds,
    this.format,
    this.selected,
    this.grid,
    this.labels,
  );
  final List<HistoryPoint> points;
  final DateTime start;
  final Duration window;
  final Color color, grid;
  final List<double> thresholds;
  final String Function(double) format;
  final HistoryPoint? selected;
  final TextStyle labels;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    var low = points.map((p) => p.min).reduce(math.min);
    var high = points.map((p) => p.max).reduce(math.max);
    for (final t in thresholds) {
      low = math.min(low, t);
      high = math.max(high, t);
    }
    final pad = math.max((high - low) * 0.1, 1.0);
    low -= pad;
    high += pad;

    double x(DateTime t) =>
        _gutter + t.difference(start).inMilliseconds / window.inMilliseconds * (size.width - _gutter);
    double y(double v) => size.height - (v - low) / (high - low) * size.height;
    void label(String text, Offset at) => (TextPainter(
      text: TextSpan(text: text, style: labels),
      textDirection: TextDirection.ltr,
    )..layout()).paint(canvas, at);

    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final v = low + (high - low) * i / 3;
      canvas.drawLine(Offset(_gutter, y(v)), Offset(size.width, y(v)), line);
      label(format(v), Offset(0, y(v) - 7));
    }
    for (final t in thresholds) {
      for (var dx = _gutter; dx < size.width; dx += 9) {
        canvas.drawLine(
          Offset(dx, y(t)),
          Offset(dx + 5, y(t)),
          Paint()
            ..color = labels.color!
            ..strokeWidth = 1.2,
        );
      }
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(_gutter, 0, size.width, size.height));
    // A hole wider than a few buckets means no data was received.
    final bucket = window.inMilliseconds / 180;
    var from = 0;
    for (var i = 1; i <= points.length; i++) {
      if (i < points.length && points[i].at.difference(points[i - 1].at).inMilliseconds < bucket * 4) {
        continue;
      }
      final run = points.sublist(from, i);
      from = i;
      final band = Path()..moveTo(x(run.first.at), y(run.first.max));
      final average = Path()..moveTo(x(run.first.at), y(run.first.avg));
      for (final p in run.skip(1)) {
        band.lineTo(x(p.at), y(p.max));
        average.lineTo(x(p.at), y(p.avg));
      }
      for (final p in run.reversed) {
        band.lineTo(x(p.at), y(p.min));
      }
      canvas.drawPath(band..close(), Paint()..color = color.withValues(alpha: 0.18));
      canvas.drawPath(
        average,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
      if (run.length == 1) {
        canvas.drawCircle(Offset(x(run.first.at), y(run.first.avg)), 2, Paint()..color = color);
      }
    }
    if (selected != null) {
      final at = x(selected!.at);
      canvas.drawLine(Offset(at, 0), Offset(at, size.height), line..color = labels.color!);
      canvas.drawCircle(Offset(at, y(selected!.avg)), 5, Paint()..color = color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChartPainter old) => true;
}
