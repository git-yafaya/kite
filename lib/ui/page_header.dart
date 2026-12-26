// 标签页顶部的大标题, 右侧放操作按钮.
import 'package:material_ui/material_ui.dart';

class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 64),
    child: Row(
      children: [
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
        ),
        ...actions,
      ],
    ),
  );
}
