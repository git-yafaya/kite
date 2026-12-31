// 列表卡片: 一行一项, 左边名称和说明, 右边结果, 选中的行垫一层淡主色.
import 'package:material_ui/material_ui.dart';

import 'soft_card.dart';
import 'theme.dart';

const _rowRadius = 18.0;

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
    this.selected = false,
    this.onTap,
    this.action,
  });

  final String title;
  final InlineSpan? detail;
  final String? result;

  /// 默认用强调色.
  final Color? resultColor;
  final bool selected;
  final VoidCallback? onTap;

  /// 最右侧的图标按钮.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: AnimatedContainer(
        duration: motionDuration(context),
        decoration: BoxDecoration(
          color: selected
              ? colors.primaryContainer
              : colors.primaryContainer.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(_rowRadius),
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
                  Expanded(child: _text(colors)),
                  if (result case final result?) ...[
                    const SizedBox(width: 12),
                    Text(
                      result,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: resultColor ?? colors.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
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
