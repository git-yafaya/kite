// 选项卡片: 上面图标和小标题, 下面滑动选择.
import 'package:material_ui/material_ui.dart';

import 'sliding_selector.dart';
import 'soft_card.dart';

class SelectorCard<T> extends StatelessWidget {
  const SelectorCard({
    super.key,
    required this.icon,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SoftCard(
    child: Column(
      children: [
        CardHeader(icon: icon, label: label),
        const SizedBox(height: 14),
        SlidingSelector(options: options, value: value, onChanged: onChanged),
      ],
    ),
  );
}
