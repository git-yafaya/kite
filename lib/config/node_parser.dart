// 把用户粘贴的文本 (分享链接或 sing-box JSON) 解析成节点. 格式不对时抛 FormatException.
import 'dart:convert';

import 'hysteria2.dart';
import 'node.dart';
import 'port.dart';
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

/// 编辑单个出站时沿用节点的 ID 和名称，不把粘贴的 tag 写回出站。
Map<String, dynamic> parseOutbound(String text) =>
    checkedOutbound(_decode(text));

/// 系统的报错是英文且不带行号, 换成能直接照着改的说法.
Object? _decode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException catch (error) {
    final end = error.offset?.clamp(0, text.length);
    final line = '\n'.allMatches(text.substring(0, end)).length + 1;
    throw FormatException('JSON 格式有误，请检查第 $line 行');
  }
}

/// 分享配置、编辑器和备份都遵循同一组出站约束。
Map<String, dynamic> checkedOutbound(Object? entry) {
  if (entry is! Map<String, dynamic> || entry['type'] is! String) {
    throw const FormatException('出站缺少 type 字段');
  }
  if (_groupTypes.contains(entry['type'])) {
    throw const FormatException('请填写一个节点出站');
  }
  checkNodeFields(entry);
  return {...entry}..remove('tag');
}

/// 内核接受缺失端口，却会拨号到 0，所以在这里拦下。
void checkNodeFields(Map<String, dynamic> outbound) {
  final server = outbound['server'];
  final port = outbound['server_port'];
  switch (outbound['type']) {
    case 'hysteria2' || 'vless' when server is String && server.contains('@'):
      throw const FormatException('服务器地址不能包含 @，请检查节点链接');
    case 'hysteria2':
      Hysteria2Fields.fromOutbound(outbound).checkedServerFields();
      // 编辑表单会预填 443，只有用户保存后这个值才会写入出站。
      final ranges = outbound['server_ports'];
      if (port == null &&
          (ranges == null || ranges is List && ranges.isEmpty)) {
        throw const FormatException('缺少端口，请填写 server_port 或 server_ports');
      }
    case 'vless':
      if (server is! String || server.trim().isEmpty) {
        throw const FormatException('请填写服务器地址');
      }
      if (port == null) throw const FormatException('缺少端口，请填写 server_port');
      if (port is! int) throw const FormatException('server_port 的类型有误');
      if (!validPort(port)) throw const FormatException('端口应在 1 到 65535 之间');
  }
}

/// 接受单个出站, 出站数组, 或带 outbounds 的完整配置.
List<Node> _parseJson(String text) {
  final json = _decode(text);
  final Object? entries = switch (json) {
    {'outbounds': final Object? outbounds} when !json.containsKey('type') =>
      outbounds,
    Map() => [json],
    _ => json,
  };
  if (entries is! List) throw const FormatException('outbounds 应为数组');

  final nodes = <Node>[];
  for (final (index, entry) in entries.indexed) {
    if (entry is Map && _groupTypes.contains(entry['type'])) continue;
    final tag = entry is Map ? entry['tag'] : null;
    final name = tag is String ? tag : '';
    try {
      nodes.add(Node.create(name: name, outbound: checkedOutbound(entry)));
    } on FormatException catch (error) {
      // 残缺链接里的密码可能同时成了服务器地址和名称, 不能写进报错.
      final unsafe =
          entry is Map && name == entry['server'] && name.contains('@');
      final label = name.trim().isEmpty || unsafe
          ? '第 ${index + 1} 个出站'
          : '节点「$name」';
      throw FormatException('$label：${error.message}');
    }
  }
  if (nodes.isEmpty) throw const FormatException('没有找到节点');
  return nodes;
}
