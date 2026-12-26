// 风筝线框图形, 从左下往右上飞, 用于空状态.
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
    // 坐标以 24 x 24 为准, 与 ic_tile.xml 相同.
    canvas.scale(size.width / 24);
    const top = Offset(22.12, 2.94);
    const right = Offset(21.33, 12.09);
    const bottom = Offset(9.36, 15.7);
    const left = Offset(12.97, 3.73);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24 / 28
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final tail = Path()
      ..moveTo(bottom.dx, bottom.dy)
      ..cubicTo(8, 17.06, 9.23, 18.64, 7.64, 20.18)
      ..cubicTo(5.8, 22.08, 4.26, 18.29, 1.88, 20.67);
    canvas
      ..drawPath(Path()..addPolygon([top, right, bottom, left], true), line)
      ..drawLine(top, bottom, line)
      ..drawLine(left, right, line)
      ..drawPath(tail, line);
  }

  @override
  bool shouldRepaint(_KitePainter old) => old.color != color;
}
