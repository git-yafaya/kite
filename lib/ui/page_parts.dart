// 各页面共用的小零件: 分组标题, 空列表提示, 出错原因, 转圈, 列表末尾的留白.
import 'package:material_ui/material_ui.dart';

/// 标签页的边距, 底部让出导航栏.
EdgeInsets tabPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom);

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class EmptyText extends StatelessWidget {
  const EmptyText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      style: TextStyle(
        fontSize: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// 出现时读屏会读出来.
class ErrorText extends StatelessWidget {
  const ErrorText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.error,
      ),
    ),
  );
}

class Spinner extends StatelessWidget {
  const Spinner({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 18,
    child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: label),
  );
}

/// 放在滚动列表最后, 让出系统导航条.
class SliverBottomGap extends StatelessWidget {
  const SliverBottomGap({super.key});

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
  );
}
