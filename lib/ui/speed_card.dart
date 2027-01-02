// 网速卡片: 上方是当前上下行和这次连接的总量, 下方是带参考网格、峰值刻度与最新采样点的实时曲线.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'labels.dart';
import 'soft_card.dart';
import 'theme.dart';

class SpeedCard extends StatelessWidget {
  const SpeedCard({super.key, required this.history, required this.total});

  final List<Traffic> history;
  final Traffic total;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (:up, :down) = history.lastOrNull ?? (up: 0, down: 0);
    Widget value(
      String arrow,
      String name,
      int bytes,
      int totalBytes,
      Color color,
    ) {
      final [number, unit] = formatSpeed(bytes).split(' ');
      return Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: '$arrow $number',
                  children: [
                    TextSpan(
                      text: ' $unit',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                ),
                semanticsLabel: '$name $number $unit',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '共 ${formatBytes(totalBytes)}',
                semanticsLabel: '$name总量 ${formatBytes(totalBytes)}',
                style: TextStyle(
                  fontSize: 13,
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SoftCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              children: [
                const CardHeader(icon: Icons.speed_rounded, label: '代理流量'),
                const SizedBox(height: 12),
                // 两列等宽, 放大太多会各自缩小, 变得一大一小.
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.15,
                  child: Row(
                    children: [
                      value('↓', '下载', down, total.down, colors.primary),
                      const SizedBox(width: 12),
                      value('↑', '上传', up, total.up, colors.onSurfaceVariant),
                    ],
                  ),
                ),
              ],
            ),
          ),
          RepaintBoundary(
            child: SizedBox(
              height: 124,
              width: double.infinity,
              child: CustomPaint(
                painter: _SpeedPainter(
                  history: history,
                  down: colors.primary,
                  up: mixOklab(
                    colors.surfaceContainer,
                    colors.onSurfaceVariant,
                    0.62,
                  ),
                  grid: colors.onSurface.withValues(
                    alpha: colors.brightness == Brightness.dark ? 0.09 : 0.07,
                  ),
                  labelColor: colors.onSurfaceVariant,
                  cardColor: colors.surfaceContainer,
                  fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeedPainter extends CustomPainter {
  const _SpeedPainter({
    required this.history,
    required this.down,
    required this.up,
    required this.grid,
    required this.labelColor,
    required this.cardColor,
    this.fontFamily,
  });

  /// 纵轴至少到 32 KB/s, 免得几十字节的心跳包画成满格.
  static const _minPeak = 32 * 1024;
  static const _topPad = 26.0;
  static const _baseline = 14.0;
  static const _endInset = 16.0;

  final List<Traffic> history;
  final Color down;
  final Color up;
  final Color grid;
  final Color labelColor;
  final Color cardColor;
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = size.height - _baseline;
    final mid = (_topPad + bottom) / 2;
    final chartWidth = max(1.0, size.width - _endInset);

    // 水平参考虚线与基线: 尚未采样时也呈现干净的仪表标尺感.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    _drawDashedHorizontal(canvas, _topPad, size.width, gridPaint);
    _drawDashedHorizontal(canvas, mid, size.width, gridPaint);
    canvas.drawLine(Offset(0, bottom), Offset(size.width, bottom), gridPaint);

    // 刚连上还没有数据.
    if (history.isEmpty) return;
    final peak = history.fold(
      _minPeak,
      (peak, item) => max(peak, max(item.up, item.down)),
    );

    // 右上角动态峰值刻度提示, 直接绘于画布以锁定量级且不受大字号挤压.
    final peakText = TextPainter(
      text: TextSpan(
        text: '峰值 ${formatSpeed(peak)}',
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: labelColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 32);
    peakText.paint(canvas, Offset(size.width - 16 - peakText.width, 4));

    final step = chartWidth / (trafficHistoryLength - 1);
    final start = trafficHistoryLength - history.length;
    double yOf(int index, int Function(Traffic) read) => index < start
        ? bottom
        : bottom - (bottom - _topPad) * read(history[index - start]) / peak;

    // 最新的点落在右侧留白前, 左边没有数据的部分画成零.
    Path curve(int Function(Traffic) read) {
      // 以相邻两点的中点为端点, 数据点为控制点, 曲线平滑无折角.
      final path = Path()..moveTo(0, yOf(0, read));
      for (var i = 1; i < trafficHistoryLength - 1; i++) {
        path.quadraticBezierTo(
          i * step,
          yOf(i, read),
          (i + 0.5) * step,
          (yOf(i, read) + yOf(i + 1, read)) / 2,
        );
      }
      return path..lineTo(chartWidth, yOf(trafficHistoryLength - 1, read));
    }

    final downCurve = curve((item) => item.down);
    final area = Path.from(downCurve)
      ..lineTo(chartWidth, bottom)
      ..lineTo(0, bottom)
      ..close();
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final latestSpot = Offset(
      chartWidth,
      yOf(trafficHistoryLength - 1, (item) => item.down),
    );
    canvas
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              down.withValues(alpha: 0.22),
              down.withValues(alpha: 0.01),
            ],
          ).createShader(
            Rect.fromLTWH(0, _topPad, chartWidth, bottom - _topPad),
          ),
      )
      ..drawPath(curve((item) => item.up), line(up, 1.5))
      ..drawPath(downCurve, line(down, 2.2))
      // 最新采样点的柔和光晕 + 描边实心指示圆点.
      ..drawCircle(
        latestSpot,
        6.5,
        Paint()..color = down.withValues(alpha: 0.20),
      )
      ..drawCircle(latestSpot, 4.0, Paint()..color = cardColor)
      ..drawCircle(latestSpot, 2.8, Paint()..color = down);
  }

  void _drawDashedHorizontal(
    Canvas canvas,
    double y,
    double width,
    Paint paint,
  ) {
    const dash = 4.0;
    const gap = 4.0;
    for (var x = 16.0; x < width - 16; x += dash + gap) {
      canvas.drawLine(
        Offset(x, y),
        Offset(min(x + dash, width - 16), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SpeedPainter old) =>
      old.history != history ||
      old.down != down ||
      old.up != up ||
      old.grid != grid ||
      old.fontFamily != fontFamily;
}
