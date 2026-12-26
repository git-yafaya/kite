// 空状态: 还没有节点时, 看板和配置都显示添加入口.
import 'package:material_ui/material_ui.dart';

import 'kite_mark.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KiteMark(size: 96, color: colors.primary),
          const SizedBox(height: 24),
          Text(
            '还没有节点',
            style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onAdd, child: const Text('添加节点')),
        ],
      ),
    );
  }
}
