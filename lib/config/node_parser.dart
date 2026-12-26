// 把用户粘贴的文本 (hysteria2:// 链接或 sing-box JSON) 解析成节点. 格式不对时抛 FormatException.
import 'dart:convert';

import 'hysteria2.dart';
import 'node.dart';

const _groupTypes = {'direct', 'block', 'dns', 'selector', 'urltest'};

/// sing-box 没有对应能力的链接参数. 忽略它们会悄悄降低安全性或连不上, 所以直接拒绝.
const _unsupportedParams = {'pinSHA256', 'ech'};

// Uri.parse 不认 "443,5000-6000" 这种多端口写法, 所以自己拆.
final _hysteria2Link = RegExp(
  r'^(?:hysteria2|hy2)://(?:([^@/?#]*)@)?(\[[^\]]+\]|[^:/?#\[\]]+)(?::([\d,-]+))?/?(?:\?([^#]*))?(?:#(.*))?$',
  caseSensitive: false,
);

/// 链接每行一个; 以 { 或 [ 开头时按 JSON 解析.
List<Node> parseNodes(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('内容为空');
  if (text.startsWith('{') || text.startsWith('[')) return _parseJson(text);
  return [
    for (final line in const LineSplitter().convert(text))
      if (line.trim().isNotEmpty) parseHysteria2Link(line.trim()),
  ];
}

Node parseHysteria2Link(String link) {
  final match = _hysteria2Link.firstMatch(link);
  if (match == null) throw const FormatException('不是有效的 hysteria2:// 链接');

  final Map<String, String> params;
  final String password;
  final String? name;
  try {
    params = Uri.splitQueryString(match[4] ?? '');
    password = Uri.decodeComponent(match[1] ?? '');
    name = match[5] == null ? null : Uri.decodeComponent(match[5]!);
  } on ArgumentError {
    throw const FormatException('链接里的百分号编码有误');
  }

  for (final param in _unsupportedParams) {
    if (params.containsKey(param)) throw FormatException('不支持链接参数 $param');
  }

  final host = match[2]!.replaceAll(RegExp(r'[\[\]]'), '');
  final fields = Hysteria2Fields(
    server: host,
    ports: match[3] ?? '443',
    password: password,
    sni: params['sni'] ?? '',
    insecure: params['insecure'] == '1',
    obfs: parseObfs(params['obfs'] ?? ''),
    obfsPassword: params['obfs-password'] ?? '',
  );
  return Node.create(
    name: name == null || name.isEmpty ? host : name,
    outbound: fields.applyTo(const {}),
  );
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
