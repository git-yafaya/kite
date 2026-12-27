// 订阅: base64 编码的链接列表. 格式不对时抛 FormatException.
import 'dart:collection';
import 'dart:convert';

import 'package:collection/collection.dart' show DeepCollectionEquality;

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

final _httpPrefix = RegExp(r'^https?://', caseSensitive: false);

/// 节点链接和 JSON 交给其他入口。先看原文，避免 Uri 把换行后的另一条链接编进订阅地址。
Uri? parseSubscriptionUrl(String text) {
  final raw = text.trim();
  if (!_httpPrefix.hasMatch(raw)) return null;
  if (raw.contains(RegExp(r'\s'))) {
    throw const FormatException('订阅地址请单独粘贴，一次一个');
  }
  final url = Uri.tryParse(raw);
  return url == null || url.host.isEmpty ? null : url;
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

// 不同版本的 JSON 字段顺序可能不同。比较名称和出站内容，保留数组的顺序。
const _contentEquality = DeepCollectionEquality();
List<Object> _content(Node node) => [node.name, node.outbound];

bool sameSubscriptionNodes(List<Node> old, List<Node> fresh) =>
    _contentEquality.equals(old.map(_content), fresh.map(_content));

/// 刷新后沿用原节点的 ID，避免同名节点换序时手选项跟着换出口。
List<Node> adoptNodes({
  required String subscriptionId,
  required List<Node> old,
  required List<Node> fresh,
}) {
  final remaining = old.toSet();
  final ids = List<String?>.filled(fresh.length, null);

  void matchBy<T>(T Function(Node) key) {
    if (remaining.isEmpty) return;
    final groups = HashMap<T, Queue<Node>>(
      equals: _contentEquality.equals,
      hashCode: _contentEquality.hash,
    );
    for (final node in remaining) {
      (groups[key(node)] ??= Queue<Node>()).add(node);
    }
    for (final (index, node) in fresh.indexed) {
      if (ids[index] != null) continue;
      final group = groups[key(node)];
      if (group == null || group.isEmpty) continue;
      final matched = group.removeFirst();
      remaining.remove(matched);
      ids[index] = matched.id;
    }
  }

  // 先在整份列表里匹配原配置。否则插在前面的新节点会拿走后面同名节点的 ID。
  matchBy(_content);
  matchBy((node) => node.name);
  return [
    for (final (index, node) in fresh.indexed)
      Node(
        id: ids[index] ?? node.id,
        name: node.name,
        outbound: node.outbound,
        subscriptionId: subscriptionId,
      ),
  ];
}
