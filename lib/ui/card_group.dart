// 分组卡片: 把相关的几行收在一张卡里, 行间用细线隔开.
import 'package:material_ui/material_ui.dart';

import 'soft_card.dart';

class CardGroup extends StatelessWidget {
  const CardGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SoftCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0)
            Divider(
              height: 1,
              thickness: 1,
              indent: 16,
              endIndent: 16,
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
            ),
          child,
        ],
      ],
    ),
  );
}
