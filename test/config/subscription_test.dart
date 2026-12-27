import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node.dart';
import 'package:kite/config/subscription.dart';

String _encode(String text) => base64.encode(utf8.encode(text));

Node _node(String name, {String? id}) =>
    Node(id: id ?? 'new-$name', name: name, outbound: {'type': 'vless'});

void main() {
  test('跳过不支持的链接并计数', () {
    final result = parseSubscription(
      _encode('hy2://a@x.com#1\r\ntrojan://b@y.com\n\nhy2://c@z.com#东京\n'),
    );
    expect(result.nodes.map((node) => node.name), ['1', '东京']);
    expect(result.skipped, 1);
  });

  test('接受折行和省略补位的 base64', () {
    final encoded = _encode('hy2://a@x.com#12').replaceAll('=', '');
    final folded = '${encoded.substring(0, 8)}\n${encoded.substring(8)}\n';
    expect(parseSubscription(folded).nodes.single.name, '12');
  });

  for (final (reason, body) in [
    ('空内容', ''),
    ('网页', '<html>login</html>'),
    ('没有可用节点', _encode('trojan://b@y.com')),
  ]) {
    test('拒绝$reason', () {
      expect(() => parseSubscription(body), throwsFormatException);
    });
  }

  test('刷新后按名称沿用旧 id, 重名的按顺序对应', () {
    final nodes = adoptNodes(
      subscriptionId: 's',
      old: [
        _node('a', id: '1'),
        _node('b', id: '2'),
        _node('a', id: '3'),
      ],
      fresh: [_node('c'), _node('a'), _node('a'), _node('b')],
    );
    expect(nodes.map((node) => node.id), ['new-c', '1', '3', '2']);
    expect(nodes.every((node) => node.subscriptionId == 's'), isTrue);
  });

  test('重名节点先保留配置没变的 ID，再按原顺序分配给有变化的节点', () {
    Node node(String id, int port) => Node(
      id: id,
      name: '同名',
      outbound: {
        'type': 'hysteria2',
        'server': 'node.example',
        'server_port': port,
      },
    );
    final old = [node('a', 443), node('b', 8443)];
    Iterable<String> refresh(List<Node> fresh) => adoptNodes(
      subscriptionId: 's',
      old: old,
      fresh: fresh,
    ).map((n) => n.id);

    final a = node('new-a', 443);
    final b = node('new-b', 8443);
    final c = node('new-c', 9443);
    expect(refresh([b, a]), ['b', 'a']);
    expect(refresh([c, a, b]), ['new-c', 'a', 'b']);
    expect(refresh([c, a]), ['b', 'a']);
    expect(refresh([b]), ['b']);
    expect(refresh([c, node('new-d', 10443)]), ['a', 'b']);
  });

  test('混淆字段顺序变化不影响同名节点匹配，跳跃端口列表仍区分顺序', () {
    Node oldNode(String id, List<String> ports) => Node(
      id: id,
      name: '同名',
      subscriptionId: 's',
      outbound: {
        'type': 'hysteria2',
        'server': 'node.example',
        'server_ports': ports,
        // 0.1.0 保存的 password 在 obfs 前面。
        'password': 'demo',
        'obfs': {'type': 'gecko', 'password': 'test'},
        'tls': {'enabled': true},
      },
    );
    final old = [
      oldNode('a', ['443:443', '8443:8443']),
      oldNode('b', ['8443:8443', '443:443']),
    ];
    final fresh = parseSubscription(
      _encode(
        'hy2://demo@node.example:8443,443?obfs=gecko&obfs-password=test#同名\n'
        'hy2://demo@node.example:443,8443?obfs=gecko&obfs-password=test#同名',
      ),
    ).nodes;
    final next = adoptNodes(subscriptionId: 's', old: old, fresh: fresh);
    expect(next.map((n) => n.id), ['b', 'a']);
    expect(sameSubscriptionNodes(old, fresh), isFalse);
    expect(sameSubscriptionNodes(old, fresh.reversed.toList()), isTrue);
  });

  test('只有 http(s) 地址算订阅', () {
    expect(parseSubscriptionUrl(' https://example.com/s/x \n')?.path, '/s/x');
    for (final text in ['hy2://a@x.com', '{"a":1}', 'https://', 'abc']) {
      expect(parseSubscriptionUrl(text), isNull, reason: text);
    }
  });

  test('订阅地址只允许首尾留白，不能把另一条链接并进地址', () {
    const url = 'https://sub.example/path%20name?group=team%20one';
    expect(parseSubscriptionUrl(' \t$url\r\n'), Uri.parse(url));
    for (final separator in ['\n', '\r\n', ' ', '\t', '\u3000']) {
      for (final other in [
        'https://another.example/feed',
        'hy2://fixture@node.example',
        'vless://demo@node.example?security=tls&type=ws',
        '{"type":"hysteria2","password":"demo"}',
      ]) {
        expect(
          () => parseSubscriptionUrl('$url$separator$other'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              '提示',
              '订阅地址请单独粘贴，一次一个',
            ),
          ),
        );
        expect(parseSubscriptionUrl('hy2://demo@a.example\n$other'), isNull);
      }
    }
    expect(parseSubscriptionUrl('{"outbounds": []}'), isNull);
    expect(
      () => parseSubscriptionUrl('HTTP://sub.example\n$url'),
      throwsFormatException,
    );
  });
}
