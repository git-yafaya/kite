// 分段选择: 选中背景在选项之间滑动.
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class SlidingSelector<T> extends StatelessWidget {
  const SlidingSelector({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final index = options.keys.toList().indexOf(value);
    return Container(
      height: 48,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: motionDuration(context),
            curve: Curves.easeOutCubic,
            alignment: Alignment(index * 2 / (options.length - 1) - 1, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / options.length,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.outline),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final MapEntry(:key, value: label) in options.entries)
                Expanded(
                  child: Semantics(
                    selected: key == value,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => onChanged(key),
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: key == value
                                ? colors.onSurface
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
