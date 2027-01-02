// 选中背景: 在等宽的几格之间滑动.
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class SlidingThumb extends StatelessWidget {
  const SlidingThumb({
    super.key,
    required this.index,
    required this.count,
    this.inset = 0,
  });

  final int index;
  final int count;

  /// 每一格里四周留出的空隙.
  final double inset;

  @override
  Widget build(BuildContext context) {
    if (count <= 0 || index < 0 || index >= count) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final alignX = count == 1 ? 0.0 : index * 2 / (count - 1) - 1;
    return AnimatedAlign(
      duration: motionDuration(context),
      curve: motionCurve,
      alignment: Alignment(alignX, 0),
      child: FractionallySizedBox(
        widthFactor: 1 / count,
        heightFactor: 1,
        child: Container(
          margin: EdgeInsets.all(inset),
          decoration: ShapeDecoration(
            color: colors.primaryContainer,
            shape: StadiumBorder(
              side: BorderSide(color: colors.primary.withValues(alpha: 0.18)),
            ),
          ),
        ),
      ),
    );
  }
}
