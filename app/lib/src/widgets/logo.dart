import 'package:material_ui/material_ui.dart';

/// A gothic-arch greenhouse with a pulse running across it.
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'GreenPulse',
    child: CustomPaint(size: Size.square(size), painter: _LogoPainter(Theme.of(context).colorScheme.primary)),
  );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.075
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.14, s * 0.92)
        ..lineTo(s * 0.14, s * 0.48)
        ..quadraticBezierTo(s * 0.18, s * 0.2, s * 0.5, s * 0.06)
        ..quadraticBezierTo(s * 0.82, s * 0.2, s * 0.86, s * 0.48)
        ..lineTo(s * 0.86, s * 0.92),
      pen,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.14, s * 0.66)
        ..lineTo(s * 0.34, s * 0.66)
        ..lineTo(s * 0.44, s * 0.4)
        ..lineTo(s * 0.57, s * 0.84)
        ..lineTo(s * 0.66, s * 0.66)
        ..lineTo(s * 0.86, s * 0.66),
      pen,
    );
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.color != color;
}
