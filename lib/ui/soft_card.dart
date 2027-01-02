// 大圆角卡片: 可点的卡片按下时略微缩小, 平时带细腻微边框勾勒层次, 选中时染上主色并描边.
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

List<BoxShadow> cardShadows(ColorScheme colors) => [
  BoxShadow(
    color: colors.shadow.withValues(
      alpha: colors.brightness == Brightness.dark ? 0.22 : 0.05,
    ),
    blurRadius: 18,
    offset: const Offset(0, 5),
  ),
];

class SoftCard extends StatefulWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.color,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final Color? color;
  final EdgeInsets padding;

  @override
  State<SoftCard> createState() => _SoftCardState();
}

class _SoftCardState extends State<SoftCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hairline = context.kiteColors.cardBorder;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(cardRadius),
    );
    return AnimatedScale(
      scale: _pressed ? 0.98 : 1,
      curve: motionCurve,
      duration: motionDuration(context),
      child: AnimatedContainer(
        duration: motionDuration(context),
        curve: motionCurve,
        decoration: ShapeDecoration(
          color:
              widget.color ??
              (widget.selected
                  ? colors.primaryContainer
                  : colors.surfaceContainer),
          shape: shape.copyWith(
            side: BorderSide(
              // 画在外侧, 内容才能铺到卡片边缘.
              strokeAlign: BorderSide.strokeAlignOutside,
              color: widget.selected
                  ? colors.primary
                  : widget.color != null
                  ? Colors.transparent
                  : hairline,
            ),
          ),
          shadows: cardShadows(colors),
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            button: widget.onTap != null,
            selected: widget.selected,
            child: InkWell(
              customBorder: shape,
              onTap: widget.onTap,
              onHighlightChanged: (pressed) =>
                  setState(() => _pressed = pressed),
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片开头的图标和小标题.
class CardHeader extends StatelessWidget {
  const CardHeader({
    super.key,
    required this.icon,
    required this.label,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: muted,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}
