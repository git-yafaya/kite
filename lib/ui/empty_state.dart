// 还没有配置时的画面: 首页的风筝在天上, 配置页的停在山坡上, 两页的山连成一片.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'kite_shape.dart';
import 'page_header.dart';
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
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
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
    ..moveTo(52, 214)
    ..lineTo(136, 214)
    ..arcToPoint(
      const Offset(136, 180),
      radius: const Radius.circular(17),
      clockwise: false,
    )
    ..lineTo(128, 180)
    ..arcToPoint(
      const Offset(77, 174),
      radius: const Radius.circular(27),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(52, 180),
      radius: const Radius.circular(20),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(52, 214),
      radius: const Radius.circular(17),
      clockwise: false,
    )
    ..close()
    ..moveTo(268, 424)
    ..lineTo(338, 424)
    ..arcToPoint(
      const Offset(338, 396),
      radius: const Radius.circular(14),
      clockwise: false,
    )
    ..lineTo(332, 396)
    ..arcToPoint(
      const Offset(290, 391),
      radius: const Radius.circular(22),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(268, 396),
      radius: const Radius.circular(17),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(268, 424),
      radius: const Radius.circular(14),
      clockwise: false,
    )
    ..close(),
  far: Path()
    ..moveTo(0, 536)
    ..cubicTo(70, 478, 142, 478, 214, 516)
    ..cubicTo(286, 554, 330, 540, 379, 492)
    ..lineTo(379, 718)
    ..lineTo(0, 718)
    ..close(),
  near: Path()
    ..moveTo(0, 602)
    ..cubicTo(92, 548, 176, 566, 250, 596)
    ..cubicTo(324, 626, 346, 606, 379, 590)
    ..lineTo(379, 718)
    ..lineTo(0, 718)
    ..close(),
);

final _Scenery _restingScenery = (
  cloud: Path()
    ..moveTo(214, 254)
    ..lineTo(312, 254)
    ..arcToPoint(
      const Offset(312, 216),
      radius: const Radius.circular(19),
      clockwise: false,
    )
    ..lineTo(303, 216)
    ..arcToPoint(
      const Offset(245, 209),
      radius: const Radius.circular(30),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(216, 216),
      radius: const Radius.circular(23),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(214, 254),
      radius: const Radius.circular(19),
      clockwise: false,
    )
    ..close()
    ..moveTo(54, 372)
    ..lineTo(116, 372)
    ..arcToPoint(
      const Offset(116, 346),
      radius: const Radius.circular(13),
      clockwise: false,
    )
    ..lineTo(111, 346)
    ..arcToPoint(
      const Offset(73, 341),
      radius: const Radius.circular(20),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(54, 346),
      radius: const Radius.circular(16),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(54, 372),
      radius: const Radius.circular(13),
      clockwise: false,
    )
    ..close(),
  far: Path()
    ..moveTo(0, 492)
    ..cubicTo(60, 440, 130, 452, 210, 494)
    ..cubicTo(290, 536, 320, 500, 379, 462)
    ..lineTo(379, 718)
    ..lineTo(0, 718)
    ..close(),
  near: Path()
    ..moveTo(0, 590)
    ..cubicTo(90, 575, 150, 540, 232, 548)
    ..cubicTo(314, 556, 340, 590, 379, 604)
    ..lineTo(379, 718)
    ..lineTo(0, 718)
    ..close(),
);
