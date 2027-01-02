// 底部悬浮的胶囊导航, 选中背景在标签之间丝滑滑动并配刻度触感.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'sliding_thumb.dart';
import 'theme.dart';

class NavBar extends StatelessWidget {
  const NavBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
  });

  static const _height = 60.0;
  static const _itemWidth = 96.0;

  final List<({IconData icon, String label})> items;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            height: _height,
            width: _itemWidth * items.length,
            decoration: ShapeDecoration(
              color: colors.surfaceContainer,
              shape: StadiumBorder(
                side: BorderSide(
                  color: dark
                      ? context.kiteColors.cardBorder
                      : colors.surfaceContainerHigh,
                ),
              ),
              shadows: [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: dark ? 0.34 : 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                children: [
                  SlidingThumb(index: index, count: items.length, inset: 5),
                  Row(
                    children: [
                      for (final (i, item) in items.indexed)
                        Expanded(child: _item(context, i, item)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _item(
    BuildContext context,
    int i,
    ({IconData icon, String label}) item,
  ) {
    final colors = Theme.of(context).colorScheme;
    final selected = i == index;
    final color = selected ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () {
          if (!selected) HapticFeedback.selectionClick();
          onChanged(i);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(item.icon, size: 22, color: color),
            const SizedBox(height: 2),
            // 胶囊高度固定, 文字不跟随系统放大.
            Text(
              item.label,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
