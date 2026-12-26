// 网速卡片: 上方是当前上下行和这次连接的总量, 下方是最近一分钟的曲线.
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
          SizedBox(
            height: 112,
            width: double.infinity,
            child: CustomPaint(
              painter: _SpeedPainter(
                history: history,
                down: colors.primary,
                up: mixOklab(
                  colors.surfaceContainer,
                  colors.onSurfaceVariant,
                  0.6,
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
  });

  /// 纵轴至少到 32 KB/s, 免得几十字节的心跳包画成满格.
  static const _minPeak = 32 * 1024;
  static const _baseline = 14.0;

  final List<Traffic> history;
  final Color down;
  final Color up;

  @override
  void paint(Canvas canvas, Size size) {
    // 刚连上还没有数据.
    if (history.isEmpty) return;
    final peak = history.fold(
      _minPeak,
      (peak, item) => max(peak, max(item.up, item.down)),
    );
    final step = size.width / (trafficHistoryLength - 1);
    final bottom = size.height - _baseline;

    // 最新的点贴着右边, 左边没有数据的部分画成零.
    Path curve(int Function(Traffic) read) {
      final start = trafficHistoryLength - history.length;
      double y(int index) => index < start
          ? bottom
          : bottom - (bottom - 2) * read(history[index - start]) / peak;
      // 以相邻两点的中点为端点, 数据点为控制点, 曲线不会出现台阶.
      final path = Path()..moveTo(0, y(0));
      for (var i = 1; i < trafficHistoryLength - 1; i++) {
        path.quadraticBezierTo(
          i * step,
          y(i),
          (i + 0.5) * step,
          (y(i) + y(i + 1)) / 2,
        );
      }
      return path..lineTo(size.width, y(trafficHistoryLength - 1));
    }

    final downCurve = curve((item) => item.down);
    final area = Path.from(downCurve)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              down.withValues(alpha: 0.24),
              down.withValues(alpha: 0.02),
            ],
          ).createShader(Offset.zero & size),
      )
      ..drawPath(curve((item) => item.up), line(up, 1.5))
      ..drawPath(downCurve, line(down, 2));
  }

  @override
  bool shouldRepaint(_SpeedPainter old) =>
      old.history != history || old.down != down || old.up != up;
}
