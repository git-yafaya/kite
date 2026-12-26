// 网速卡片: 上方是当前上下行, 下方是最近一分钟的曲线.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'labels.dart';
import 'soft_card.dart';
import 'theme.dart';

class SpeedCard extends StatelessWidget {
  const SpeedCard({super.key, required this.history});

  final List<Traffic> history;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (:up, :down) = history.lastOrNull ?? (up: 0, down: 0);
    Widget value(String text, Color color) => Expanded(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    return SoftCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              children: [
                const CardHeader(icon: Icons.speed_rounded, label: '网速'),
                const SizedBox(height: 12),
                Row(
                  children: [
                    value('↓ ${formatSpeed(down)}', colors.primary),
                    const SizedBox(width: 12),
                    value('↑ ${formatSpeed(up)}', colors.onSurfaceVariant),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(
            height: 88,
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
      final path = Path()..moveTo(0, y(0));
      for (var i = 1; i < trafficHistoryLength; i++) {
        final middle = (i - 0.5) * step;
        path.cubicTo(middle, y(i - 1), middle, y(i), i * step, y(i));
      }
      return path;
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
      ..drawPath(area, Paint()..color = down.withValues(alpha: 0.12))
      ..drawPath(curve((item) => item.up), line(up, 1.5))
      ..drawPath(downCurve, line(down, 2));
  }

  @override
  bool shouldRepaint(_SpeedPainter old) =>
      old.history != history || old.down != down || old.up != up;
}
