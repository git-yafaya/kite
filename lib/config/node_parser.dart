// 把用户粘贴的文本 (分享链接或 sing-box JSON) 解析成节点. 格式不对时抛 FormatException.
import 'dart:convert';

import 'hysteria2.dart';
import 'node.dart';
import 'share_link.dart';

const _groupTypes = {'direct', 'block', 'dns', 'selector', 'urltest'};

/// 链接每行一个; 以 { 或 [ 开头时按 JSON 解析.
List<Node> parseNodes(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('内容为空');
  if (text.startsWith('{') || text.startsWith('[')) return _parseJson(text);
  return [
    for (final line in const LineSplitter().convert(text))
      if (line.trim().isNotEmpty) parseShareLink(line.trim()),
  ];
}

/// 接受单个出站, 出站数组, 或带 outbounds 的完整配置.
List<Node> _parseJson(String text) {
  final Object? json = jsonDecode(text);
  final Object? entries = switch (json) {
    {'outbounds': final Object? outbounds} when !json.containsKey('type') =>
      outbounds,
    Map() => [json],
    _ => json,
  };
  if (entries is! List) throw const FormatException('outbounds 应为数组');

  final nodes = <Node>[];
  for (final entry in entries) {
    if (entry is! Map<String, dynamic> || entry['type'] is! String) {
      throw const FormatException('出站缺少 type 字段');
    }
    if (_groupTypes.contains(entry['type'])) continue;
    // 提前暴露类型错误, 否则要到编辑节点时才会出错.
    if (entry['type'] == 'hysteria2') Hysteria2Fields.fromOutbound(entry);
    final tag = entry['tag'];
    final server = entry['server'];
    nodes.add(
      Node.create(
        name: tag is String && tag.isNotEmpty
            ? tag
            : server is String
            ? server
            : entry['type'] as String,
        outbound: {...entry}..remove('tag'),
      ),
    );
  }
  if (nodes.isEmpty) throw const FormatException('没有找到节点');
  return nodes;
}
