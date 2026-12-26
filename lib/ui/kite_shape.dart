// 风筝图形, 从左下往右上飞, 和桌面图标是同一只.
import 'package:material_ui/material_ui.dart';

/// 画在 24 x 24 的坐标里, 与 ic_tile.xml 相同, 大小和位置由调用方变换画布.
void paintKite(Canvas canvas, {required Color line, required Color sail}) {
  const top = Offset(22.12, 2.94);
  const right = Offset(21.33, 12.09);
  const bottom = Offset(9.36, 15.7);
  const left = Offset(12.97, 3.73);
  final stroke = Paint()
    ..color = line
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.36
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final cloth = Path()..addPolygon([top, right, bottom, left], true);
  final tail = Path()
    ..moveTo(bottom.dx, bottom.dy)
    ..cubicTo(8, 17.06, 9.23, 18.64, 7.64, 20.18)
    ..cubicTo(5.8, 22.08, 4.26, 18.29, 1.88, 20.67);
  canvas
    ..drawPath(cloth, Paint()..color = sail)
    ..drawPath(cloth, stroke)
    ..drawLine(top, bottom, stroke)
    ..drawLine(left, right, stroke)
    ..drawPath(tail, stroke);
}
