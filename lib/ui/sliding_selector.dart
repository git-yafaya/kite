// 分段选择: 选中背景在选项之间丝滑滑动, 切换时带轻微刻度触感.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'sliding_thumb.dart';
import 'theme.dart';

class SlidingSelector<T> extends StatelessWidget {
  const SlidingSelector({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.color,
  });

  static const _height = 48.0;
  static const _inset = 4.0;

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  /// 底槽颜色, 默认是放在卡片里用的页面色.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final index = options.keys.toList().indexOf(value);
    return Container(
      height: _height,
      padding: const EdgeInsets.all(_inset),
      decoration: BoxDecoration(
        color: color ?? colors.surface,
        borderRadius: BorderRadius.circular(_height / 2),
        border: color != null
            ? Border.all(color: context.kiteColors.cardBorder)
            : null,
      ),
      child: Stack(
        children: [
          SlidingThumb(index: index, count: options.length),
          Row(
            children: [
              for (final MapEntry(:key, value: label) in options.entries)
                Expanded(
                  child: Semantics(
                    selected: key == value,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(_height / 2 - _inset),
                      onTap: () {
                        if (key != value) HapticFeedback.selectionClick();
                        onChanged(key);
                      },
                      child: Center(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: key == value
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: key == value
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
