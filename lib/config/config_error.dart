// 根据实际生成的出站顺序或 tag，把内核的检查结果对应到界面里的节点。
import 'node.dart';

final _index = RegExp(r'(?:initialize outbound|outbounds)\[(\d+)\]');
final _tag = RegExp(r'outbound\[([^\]]+)\]');

String describeConfigError(
  String message,
  List<Node> nodes,
  List<dynamic> outbounds,
) {
  final matchIndex = switch (_index.firstMatch(message)) {
    final match? => int.tryParse(match[1]!),
    null => null,
  };
  final entry =
      matchIndex != null && matchIndex >= 0 && matchIndex < outbounds.length
      ? outbounds[matchIndex]
      : null;
  final tag = entry is Map ? entry['tag'] : _tag.firstMatch(message)?.group(1);
  final node = nodes.where((n) => n.id == tag).firstOrNull;
  final name = node?.name ?? (nodes.length == 1 ? nodes.single.name : null);
  final reason = switch (message) {
    _ when message.contains('TLS required') => '请启用 TLS',
    _ when message.contains('dependency[') && message.contains('not found') =>
      '找不到引用的出站，请检查 detour',
    _ when message.contains('domain resolver not found') => '找不到指定的 DNS 解析器',
    _ => message,
  };
  return name == null ? reason : '节点「$name」：$reason';
}
