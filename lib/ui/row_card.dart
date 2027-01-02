// 列表卡片: 一行一项, 左边名称和说明, 右边结果或胶囊徽章, 选中的行带清亮主色胶囊底与指示竖条.
import 'package:material_ui/material_ui.dart';

import 'soft_card.dart';
import 'theme.dart';

const _rowRadius = 18.0;

/// 保护独立滚动列表卡片在向下滚动时的顶部大圆角轮廓, 不裁切两侧与底部阴影.
class ScrollCardViewport extends StatelessWidget {
  const ScrollCardViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ClipPath(clipper: const _TopCardClipper(), child: child);
}

class _TopCardClipper extends CustomClipper<Path> {
  const _TopCardClipper();

  @override
  Path getClip(Size size) {
    if (size.width <= 32 || size.height <= 0) {
      return Path()..addRect(Offset.zero & size);
    }
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(cardRadius)),
    );
    final topCap = shape.getOuterPath(
      Rect.fromLTWH(16, 0, size.width - 32, cardRadius * 2),
    );
    // 顶部 cardRadius 高度内裁出与卡片一致的超椭圆上圆角, 下方放通全宽保留阴影.
    if (size.height <= cardRadius) return topCap;
    return Path.combine(
      PathOperation.union,
      topCap,
      Path()..addRect(Rect.fromLTRB(0, cardRadius, size.width, size.height)),
    );
  }

  @override
  bool shouldReclip(_TopCardClipper oldClipper) => false;
}

/// 底色随内容一起滚动的卡片, 只构建看得见的行, 项目再多也不卡.
class SliverCard extends StatelessWidget {
  const SliverCard({super.key, required this.padding, required this.sliver});

  final EdgeInsets padding;
  final Widget sliver;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: DecoratedSliver(
        decoration: ShapeDecoration(
          color: colors.surfaceContainer,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(cardRadius),
            side: BorderSide(
              strokeAlign: BorderSide.strokeAlignOutside,
              color: context.kiteColors.cardBorder,
            ),
          ),
          shadows: cardShadows(colors),
        ),
        sliver: SliverPadding(padding: padding, sliver: sliver),
      ),
    );
  }
}

class SliverRowCard extends StatelessWidget {
  const SliverRowCard({super.key, required this.rows});

  final List<RowItem> rows;

  @override
  Widget build(BuildContext context) => SliverCard(
    padding: const EdgeInsets.all(6),
    sliver: SliverList.list(children: rows),
  );
}

class RowItem extends StatelessWidget {
  const RowItem({
    super.key,
    required this.title,
    this.detail,
    this.result,
    this.resultColor,
    this.resultPill = false,
    this.selected = false,
    this.onTap,
    this.action,
  });

  final String title;
  final InlineSpan? detail;
  final String? result;

  /// 默认用强调色.
  final Color? resultColor;

  /// 为 true 时把右侧结果渲染为醒目/柔和的胶囊标签 (如 "代理" / "直连").
  final bool resultPill;
  final bool selected;
  final VoidCallback? onTap;

  /// 最右侧的图标按钮.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = motionDuration(context);
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: AnimatedContainer(
        duration: duration,
        curve: motionCurve,
        decoration: BoxDecoration(
          color: selected
              ? colors.primaryContainer
              : colors.primaryContainer.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(_rowRadius),
          border: Border.all(
            color: selected
                ? colors.primary.withValues(alpha: 0.24)
                : Colors.transparent,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(_rowRadius),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 60),
              padding: EdgeInsets.only(
                left: 10,
                right: action == null ? 10 : 0,
              ),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: duration,
                    curve: motionCurve,
                    width: selected ? 3.5 : 0,
                    height: 22,
                    margin: EdgeInsets.only(right: selected ? 8 : 0),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Expanded(child: _text(colors)),
                  if (result case final result?) ...[
                    const SizedBox(width: 10),
                    _buildResult(colors, result),
                  ],
                  ?action,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResult(ColorScheme colors, String text) {
    final fg = resultColor ?? colors.primary;
    if (!resultPill) {
      return Text(
        text,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    }
    final isPrimary = resultColor == null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: ShapeDecoration(
        color: isPrimary
            ? colors.primaryContainer
            : colors.surfaceContainerHigh.withValues(alpha: 0.72),
        shape: StadiumBorder(
          side: BorderSide(
            color: isPrimary
                ? colors.primary.withValues(alpha: 0.22)
                : Colors.transparent,
          ),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: isPrimary ? FontWeight.w600 : FontWeight.w500,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _text(ColorScheme colors) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            height: 22 / 16,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        if (detail case final detail?)
          Text.rich(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 18 / 13,
              color: colors.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    ),
  );
}
