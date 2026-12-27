// 节点模型: 以 sing-box 出站 JSON 为唯一数据源, 这样粘贴的原始 JSON 不会丢字段.
import 'dart:math';

class Node {
  Node({
    required this.id,
    required String name,
    required this.outbound,
    this.subscriptionId,
  }) : _name = name.trim().isEmpty ? _defaultName(outbound) : name;

  Node.create({required String name, required Map<String, dynamic> outbound})
    : this(id: randomId(), name: name, outbound: outbound);

  Node.fromJson(Map<String, dynamic> json)
    : this(
        id: json['id'] as String,
        name: json['name'] as String,
        outbound: json['outbound'] as Map<String, dynamic>,
        subscriptionId: json['subscription'] as String?,
      );

  // 分享链接、JSON 和旧版已保存的数据都可能只有空白名称。
  static String _defaultName(Map<String, dynamic> outbound) {
    final server = outbound['server'];
    return server is String && server.trim().isNotEmpty
        ? server
        : outbound['type'] as String;
  }

  /// 同时用作 sing-box 出站的 tag, 因此节点可以重名, 改名也不影响内核记住的选择.
  final String id;
  final String _name;

  // 旧版可能把残缺链接中的用户信息同时存成主机名和默认名称。保留原数据供修复。
  String get name => _name == outbound['server'] && hasServerUserInfo(outbound)
      ? outbound['type'] as String
      : _name;

  /// 不含 tag 的出站配置.
  final Map<String, dynamic> outbound;

  /// 来自哪个订阅, 手动添加的为 null.
  final String? subscriptionId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': _name,
    'outbound': outbound,
    'subscription': ?subscriptionId,
  };
}

bool hasServerUserInfo(Map<String, dynamic> outbound) {
  final type = outbound['type'];
  final server = outbound['server'];
  return (type == 'hysteria2' || type == 'vless') &&
      server is String &&
      server.contains('@');
}

String randomId() {
  final random = Random.secure();
  return List.generate(
    8,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
