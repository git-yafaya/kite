// 订阅: base64 编码的链接列表. 格式不对时抛 FormatException.
import 'dart:convert';

import 'node.dart';
import 'port.dart';
import 'share_link.dart';

class Subscription {
  Subscription({required this.id, required this.url});

  Subscription.create(this.url) : id = randomId();

  Subscription.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      url = Uri.parse(json['url'] as String);

  final String id;
  final Uri url;

  /// 地址里可能带密钥, 界面上只显示主机名.
  String get name => url.host;

  Map<String, dynamic> toJson() => {'id': id, 'url': '$url'};
}

/// 不是单个 http(s) 地址时返回 null.
Uri? parseSubscriptionUrl(String text) {
  final url = Uri.tryParse(text.trim());
  if (url == null || !url.isScheme('http') && !url.isScheme('https')) {
    return null;
  }
  return url.host.isEmpty ? null : url;
}

// Uri 接受负数或超过 65535 的端口。仍将这类输入识别为订阅，下载前给出端口错误。
bool validSubscriptionPort(Uri url) => validPort(url.port);

/// 不支持的链接跳过并计数, 一条可用的都没有才算失败.
({List<Node> nodes, int skipped}) parseSubscription(String body) {
  final String text;
  try {
    final encoded = body.replaceAll(RegExp(r'\s'), '');
    text = utf8.decode(base64.decode(base64.normalize(encoded)));
  } on FormatException {
    throw const FormatException('订阅内容不是 base64 链接列表');
  }

  final nodes = <Node>[];
  var skipped = 0;
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    try {
      nodes.add(parseShareLink(line.trim()));
    } on FormatException {
      skipped++;
    }
  }
  if (nodes.isEmpty) throw const FormatException('订阅里没有可用的节点');
  return (nodes: nodes, skipped: skipped);
}

/// 给刷新得到的节点标上来源, 并按名称沿用旧 id, 这样选中的节点刷新后不会丢.
List<Node> adoptNodes({
  required String subscriptionId,
  required List<Node> old,
  required List<Node> fresh,
}) {
  final pool = [...old];
  return [
    for (final node in fresh)
      Node(
        id: _takeId(pool, node.name) ?? node.id,
        name: node.name,
        outbound: node.outbound,
        subscriptionId: subscriptionId,
      ),
  ];
}

/// 取走后不再参与匹配, 重名的节点因此按先后顺序对应.
String? _takeId(List<Node> pool, String name) {
  final index = pool.indexWhere((node) => node.name == name);
  return index < 0 ? null : pool.removeAt(index).id;
}
