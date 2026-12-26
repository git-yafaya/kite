import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/appearance.dart';
import 'package:kite/config/backup.dart';
import 'package:kite/config/node.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/config/subscription.dart';

void main() {
  final backup = Backup(
    nodes: [
      Node(
        id: 'a1',
        name: '日本',
        outbound: {
          'type': 'hysteria2',
          'server': 'a.example',
          'server_ports': ['443:443', '8000:9000'],
          'password': 'fixture',
          'tls': {'enabled': true, 'server_name': 'a.example'},
          'obfs': {
            'type': 'gecko',
            'password': 'example',
            'min_packet_size': 700,
          },
          'detour': 'direct',
        },
      ),
      Node(
        id: 'b2',
        name: '日本',
        subscriptionId: 's1',
        outbound: {
          'type': 'vless',
          'uuid': '11111111-1111-4111-a111-111111111111',
          'server': 'b.example',
          'server_port': 443,
          'tls': {'enabled': true},
          'transport': {'type': 'ws', 'path': '/demo'},
        },
      ),
    ],
    subscriptions: [
      Subscription(
        id: 's1',
        url: Uri.parse('https://sub.example/list?code=fixture'),
      ),
    ],
    selected: 'b2',
    mode: RouteMode.global,
    appScope: AppScope.exclude,
    scopedApps: {'org.example.test', 'com.android.chrome'},
    siteRules: const [
      SiteRule(site: 'a.example', direct: true),
      SiteRule(site: '192.0.2.11', direct: false),
    ],
    blockAds: true,
    appearance: Appearance.dark,
    connectOnBoot: false,
    connectOnLaunch: true,
    hiddenFromRecents: true,
  );
  Map<String, dynamic> data() =>
      jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;

  test('重名、订阅归属、出站原始字段和各项设置完整往返', () {
    final decoded = Backup.decode(jsonEncode(backup));
    expect(jsonDecode(jsonEncode(decoded)), data());
    expect(decoded.nodes.last.subscriptionId, 's1');
    expect(decoded.nodes.first.outbound['detour'], 'direct');
    expect(decoded.selected, 'b2');
    expect(decoded.subscriptions.single.url.query, 'code=fixture');
  });

  test('旧版空白名称在加载和恢复时取出站服务器，保留 ID 和归属', () {
    final value = data();
    final row = value['nodes'][1] as Map<String, dynamic>;
    row['name'] = '   ';
    expect(Node.fromJson(row).name, 'b.example');
    final decoded = Backup.decode(jsonEncode(value));
    expect(decoded.nodes.last.name, 'b.example');
    expect(decoded.nodes.last.subscriptionId, 's1');
    expect(decoded.selected, decoded.nodes.last.id);
    expect(Backup.decode(jsonEncode(decoded)).nodes.last.name, 'b.example');
  });

  test('找不到原选择时恢复为自动，空列表也是有效配置', () {
    final value = data()..['selected'] = 'gone';
    expect(Backup.decode(jsonEncode(value)).selected, autoTag);
    value['nodes'] = [];
    value['subscriptions'] = [];
    expect(Backup.decode(jsonEncode(value)).nodes, isEmpty);
  });

  test('拒绝不适用的文件及版本，错误不回显原始内容', () {
    for (final text in [
      '',
      '[]',
      '{"nodes":[]}',
      '{"token":"private_value"',
      '{"format":"kite-backup","version":0}',
    ]) {
      expect(
        () => Backup.decode(text),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            '错误脱敏',
            isNot(contains('private_value')),
          ),
        ),
      );
    }
    expect(
      () => Backup.decode(jsonEncode(data()..['version'] = 2)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          '提示',
          contains('更新 Kite'),
        ),
      ),
    );
  });

  test('缺少任一必填设置不以默认值覆盖现有数据', () {
    for (final key in data().keys) {
      expect(
        () => Backup.decode(jsonEncode(data()..remove(key))),
        throwsFormatException,
        reason: key,
      );
    }
  });

  test('拒绝无效类型、重复标识、无效引用和错误的规则或应用', () {
    final damage = <void Function(Map<String, dynamic>)>[
      (m) => m['mode'] = 'test',
      (m) => m['blockAds'] = 'true',
      (m) => m['appScope'] = 42,
      (m) => m['appearance'] = 'night',
      (m) => m['subscriptions'][0]['url'] = 'file:///etc/test',
      (m) => m['subscriptions'][0]['url'] = 'http://sub.example:0/list',
      (m) => m['subscriptions'][0]['url'] = 'http://sub.example:-1/list',
      (m) => m['subscriptions'][0]['url'] = 'https://sub.example:65536/list',
      (m) => m['subscriptions'].add(m['subscriptions'][0]),
      (m) => m['nodes'][0] = false,
      (m) => m['nodes'][0]['id'] = 'auto',
      (m) => m['nodes'][0]['id'] = 'b2',
      (m) => m['nodes'][0]['name'] = null,
      (m) => m['nodes'][0]['outbound']['server_ports'] = ['90:10'],
      (m) => m['nodes'][0]['outbound'].remove('server_ports'),
      (m) => m['nodes'][1]['outbound'].remove('server_port'),
      (m) => m['nodes'][1]['outbound']['server_port'] = 0,
      (m) => m['nodes'][1]['outbound'].remove('server'),
      (m) => m['nodes'][1]['outbound'] = {'type': 'selector'},
      (m) => m['nodes'][1]['subscription'] = 'missing',
      (m) => m['siteRules'][0]['site'] = 'not valid',
      (m) => m['siteRules'][0]['direct'] = 1,
      (m) => m['siteRules'].add(m['siteRules'][0]),
      (m) => m['scopedApps'] = ['invalid package'],
      (m) => m['scopedApps'] = [{}],
      (m) => m['connectOnBoot'] = 1,
      (m) => m['hiddenFromRecents'] = null,
      (m) => m['connectOnLaunch'] = 'yes',
    ];
    for (final (i, change) in damage.indexed) {
      final value = data();
      change(value);
      expect(
        () => Backup.decode(jsonEncode(value)),
        throwsFormatException,
        reason: 'case $i',
      );
    }
  });
}
