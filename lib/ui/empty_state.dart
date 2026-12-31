// 还没有配置时的画面: 首页的风筝在天上, 配置页的停在山坡上, 两页的山连成一片.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'kite_shape.dart';
import 'page_header.dart';
import 'page_parts.dart';
import 'soft_card.dart';
import 'theme.dart';

enum EmptyScene { flying, resting }

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    required this.scene,
    required this.onAdd,
  });

  static const _minHeight = 360.0;

  final String title;
  final EmptyScene scene;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: tabPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(title),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: _minHeight),
                  child: _picture(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _picture(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      color: theme.colorScheme.primaryContainer,
      padding: EdgeInsets.zero,
      child: CustomPaint(
        painter: _ScenePainter(scene, theme.colorScheme),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '还没有配置',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
              ),
              FilledButton(
                onPressed: onAdd,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(wideButtonHeight),
                ),
                child: const Text('添加订阅或节点'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  const _ScenePainter(this.scene, this.colors);

  /// 下面的坐标都以这个尺寸为准, 居中铺满, 多出的部分裁掉.
  static const _canvas = Size(379, 718);

  final EmptyScene scene;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final fitted = applyBoxFit(BoxFit.cover, _canvas, size);
    final scale = fitted.destination.width / fitted.source.width;
    canvas
      ..translate(
        (size.width - _canvas.width * scale) / 2,
        (size.height - _canvas.height * scale) / 2,
      )
      ..scale(scale);

    final light = colors.brightness == Brightness.light;
    final (:cloud, :far, :near) = switch (scene) {
      EmptyScene.flying => _flyingScenery,
      EmptyScene.resting => _restingScenery,
    };
    Color hill(double amount) =>
        mixOklab(colors.surfaceContainer, colors.primary, amount);
    void fill(Path path, Color color) =>
        canvas.drawPath(path, Paint()..color = color);
    fill(
      cloud,
      light
          ? mixOklab(colors.primaryContainer, colors.onPrimary, 0.65)
          : mixOklab(colors.primaryContainer, colors.onSurface, 0.09),
    );
    fill(far, hill(0.28));
    fill(near, hill(0.42));

    switch (scene) {
      case EmptyScene.flying:
        canvas
          ..drawPath(
            Path()
              ..moveTo(271, 235)
              ..cubicTo(262, 392, 190, 508, 92, 572),
            Paint()
              ..color = colors.primary
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..strokeCap = StrokeCap.round,
          )
          ..translate(130, 150)
          ..scale(9);
      case EmptyScene.resting:
        canvas
          ..translate(196, 552)
          ..rotate(25 * pi / 180)
          ..scale(8)
          ..translate(-9.36, -15.7);
    }
    paintKite(canvas, line: colors.primary, sail: colors.onPrimaryFixed);
  }

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.scene != scene || old.colors != colors;
}

typedef _Scenery = ({Path cloud, Path far, Path near});

final _Scenery _flyingScenery = (
  cloud: Path()
    ..addPath(
      _cloud(52, 214, const [
        (136, 214, 0),
        (136, 180, 17),
        (128, 180, 0),
        (77, 174, 27),
        (52, 180, 20),
        (52, 214, 17),
      ]),
      Offset.zero,
    )
    ..addPath(
      _cloud(268, 424, const [
        (338, 424, 0),
        (338, 396, 14),
        (332, 396, 0),
        (290, 391, 22),
        (268, 396, 17),
        (268, 424, 14),
      ]),
      Offset.zero,
    ),
  far: _hill(536)
    ..cubicTo(70, 478, 142, 478, 214, 516)
    ..cubicTo(286, 554, 330, 540, 379, 492),
  near: _hill(602)
    ..cubicTo(92, 548, 176, 566, 250, 596)
    ..cubicTo(324, 626, 346, 606, 379, 590),
);

final _Scenery _restingScenery = (
  cloud: Path()
    ..addPath(
      _cloud(214, 254, const [
        (312, 254, 0),
        (312, 216, 19),
        (303, 216, 0),
        (245, 209, 30),
        (216, 216, 23),
        (214, 254, 19),
      ]),
      Offset.zero,
    )
    ..addPath(
      _cloud(54, 372, const [
        (116, 372, 0),
        (116, 346, 13),
        (111, 346, 0),
        (73, 341, 20),
        (54, 346, 16),
        (54, 372, 13),
      ]),
      Offset.zero,
    ),
  far: _hill(492)
    ..cubicTo(60, 440, 130, 452, 210, 494)
    ..cubicTo(290, 536, 320, 500, 379, 462),
  near: _hill(590)
    ..cubicTo(90, 575, 150, 540, 232, 548)
    ..cubicTo(314, 556, 340, 590, 379, 604),
);

/// [steps] 依次是终点和圆弧半径, 半径为 0 时画直线.
Path _cloud(double x, double y, List<(double, double, double)> steps) {
  final path = Path()..moveTo(x, y);
  for (final (x, y, radius) in steps) {
    path.arcToPoint(
      Offset(x, y),
      radius: Radius.circular(radius),
      clockwise: false,
    );
  }
  return path..close();
}

/// 从画面底部右侧绕到左侧 [y] 处, 接着往右画山脊, 填充时自动闭合.
Path _hill(double y) => Path()
  ..moveTo(379, 718)
  ..lineTo(0, 718)
  ..lineTo(0, y);
