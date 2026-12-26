import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node_parser.dart';
import 'package:kite/config/singbox_config.dart';

void main() {
  test('节点 id 用作 tag, 并进入 selector 和 urltest', () {
    final nodes = parseNodes('hy2://a@x.com#same\nhy2://b@y.com#same');
    final config = buildConfig(
      nodes: nodes,
      selected: nodes.last.id,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    final ids = [for (final node in nodes) node.id];
    final outbounds = {
      for (final outbound in config['outbounds'] as List)
        outbound['tag']: outbound,
    };
    expect(ids.toSet().length, 2);
    expect(outbounds[proxyTag]['outbounds'], [autoTag, ...ids]);
    expect(outbounds[proxyTag]['default'], ids.last);
    expect(outbounds[autoTag]['outbounds'], ids);
    expect(outbounds[ids.first]['server'], 'x.com');
    expect(config['experimental']['clash_api'], {
      'external_controller': '127.0.0.1:9797',
      'secret': 'secret',
    });
  });

  test('直连和全局模式的规则排在分流规则之前', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    for (final rules in [config['route']['rules'], config['dns']['rules']]) {
      final list = rules as List;
      final modes = list.lastIndexWhere((r) => r.containsKey('clash_mode'));
      final ruleSet = list.indexWhere((r) => r.containsKey('rule_set'));
      expect(modes, lessThan(ruleSet));
    }
  });

  test('分应用: 仅选中时始终带上 Kite, 名单为空也不会变成全部走代理', () {
    Map<String, dynamic> tun(AppScope scope, Set<String> apps) => buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      appScope: scope,
      scopedApps: apps,
    )['inbounds'][0];

    final all = tun(AppScope.all, {'a'});
    expect(all.containsKey('include_package'), isFalse);
    expect(all.containsKey('exclude_package'), isFalse);
    expect(tun(AppScope.include, {'a'})['include_package'], [
      'com.yafaya.kite',
      'a',
    ]);
    expect(tun(AppScope.include, {})['include_package'], ['com.yafaya.kite']);
    expect(tun(AppScope.exclude, {'a'})['exclude_package'], ['a']);
  });
}
