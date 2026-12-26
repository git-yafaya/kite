// 风筝线框图形, 用于空状态.
import 'package:material_ui/material_ui.dart';

class KiteMark extends StatelessWidget {
  const KiteMark({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _KitePainter(color));
}

class _KitePainter extends CustomPainter {
  const _KitePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(double x, double y) => Offset(x * size.width, y * size.height);
    final top = at(0.5, 0.02);
    final right = at(0.84, 0.32);
    final bottom = at(0.5, 0.76);
    final left = at(0.16, 0.32);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width / 28
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final tail = Path()
      ..moveTo(bottom.dx, bottom.dy)
      ..cubicTo(
        size.width * 0.68,
        size.height * 0.84,
        size.width * 0.36,
        size.height * 0.9,
        size.width * 0.56,
        size.height,
      );
    canvas
      ..drawPath(Path()..addPolygon([top, right, bottom, left], true), line)
      ..drawLine(top, bottom, line)
      ..drawLine(left, right, line)
      ..drawPath(tail, line);
  }

  @override
  bool shouldRepaint(_KitePainter old) => old.color != color;
}
