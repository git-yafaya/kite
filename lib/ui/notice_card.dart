// 更新公告卡片: 显示 NOTICE.md 的内容, 只认公告用到的标题, 列表, 正文和备注.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'soft_card.dart';

class NoticeCard extends StatelessWidget {
  const NoticeCard(this.markdown, {super.key});

  final String markdown;

  @override
  Widget build(BuildContext context) => SoftCard(
    // 读屏按行顺序朗读，不把全部正文合成一段。
    child: Semantics(
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in const LineSplitter().convert(markdown))
            if (line.isNotEmpty)
              _line(line, Theme.of(context).colorScheme.onSurfaceVariant),
        ],
      ),
    ),
  );

  Widget _line(String line, Color muted) {
    if (line.startsWith('# ')) return _heading(line.substring(2), 16, 0);
    if (line.startsWith('## ')) return _heading(line.substring(3), 15, 20);
    if (line.startsWith('### ')) {
      return _heading(line.substring(4), 14, 12, muted);
    }
    const body = TextStyle(fontSize: 14, height: 22 / 14);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: line.startsWith('- ')
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 14,
                    child: ExcludeSemantics(
                      child: Text('•', style: body.copyWith(color: muted)),
                    ),
                  ),
                  Expanded(child: Text(line.substring(2), style: body)),
                ],
              )
            : line.startsWith('*') && line.endsWith('*')
            ? Text(
                line.substring(1, line.length - 1),
                style: TextStyle(fontSize: 13, height: 22 / 13, color: muted),
              )
            : Text(line, style: body),
      ),
    );
  }

  Widget _heading(String text, double size, double top, [Color? color]) =>
      Padding(
        padding: EdgeInsets.only(top: top),
        child: Semantics(
          header: true,
          child: Text(
            text,
            style: TextStyle(
              fontSize: size,
              height: 22 / size,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      );
}
