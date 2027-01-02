import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node_parser.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/config/site_rule.dart';

void main() {
  test('节点 id 用作 tag, 并进入 selector 和 urltest', () {
    final nodes = parseNodes('hy2://a@x.com#same\nhy2://b@y.com#same');
    final config = buildConfig(
      nodes: nodes,
      selected: nodes.last.id,
      mode: RouteMode.global,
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
    expect(outbounds[proxyTag]['interrupt_exist_connections'], isTrue);
    expect(outbounds[autoTag], {
      'type': 'urltest',
      'tag': autoTag,
      'outbounds': ids,
      'interval': '2m',
      'tolerance': 20,
      'idle_timeout': '20m',
    });
    expect(outbounds[ids.first]['server'], 'x.com');
    expect(config['experimental']['clash_api'], {
      'external_controller': '127.0.0.1:9797',
      'secret': 'secret',
      'default_mode': 'Global',
    });
  });

  test('直连和全局模式的规则排在分流规则之前', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    for (final rules in [config['route']['rules'], config['dns']['rules']]) {
      final list = rules as List;
      final modes = list.lastIndexWhere(
        (r) => {'Global', 'Direct'}.contains(r['clash_mode']),
      );
      final ruleSet = list.indexWhere((r) => r.containsKey('rule_set'));
      expect(modes, lessThan(ruleSet));
    }
    // 三种模式都要在规则里出现, 否则内核不认, 切换会被忽略.
    expect(
      {
        for (final rule in config['dns']['rules'] as List)
          if (rule['clash_mode'] != null) rule['clash_mode'],
      },
      {for (final mode in RouteMode.values) mode.clashName},
    );
  });

  test('查出口 IP 的入站要密码, 并按用户名走对应节点, 优先于其他规则', () {
    final nodes = parseNodes('hy2://a@x.com\nhy2://b@y.com');
    final config = buildConfig(
      nodes: nodes,
      selected: autoTag,
      mode: RouteMode.direct,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    final inbound = config['inbounds'][1];
    expect(inbound['listen'], '127.0.0.1');
    expect(inbound['users'], [
      for (final node in nodes) {'username': node.id, 'password': 'secret'},
    ]);
    expect((config['route']['rules'] as List).take(2), [
      for (final node in nodes)
        {'inbound': inbound['tag'], 'auth_user': node.id, 'outbound': node.id},
    ]);
  });

  test('分应用: 仅选中时始终带上 Kite, 名单为空也不会变成全部走代理', () {
    Map<String, dynamic> tun(AppScope scope, Set<String> apps) => buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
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

  test('自己指定的规则: 只在规则模式生效, 优先于默认规则, 更具体的在前', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      siteRules: const [
        SiteRule(site: 'example.com', direct: true),
        SiteRule(site: 'www.example.com', direct: false),
        SiteRule(site: '192.168.1.2', direct: false),
        SiteRule(site: '2001:db8::1', direct: true),
      ],
    );
    final routes = config['route']['rules'] as List;
    final custom = routes.where((r) => r['clash_mode'] == 'Rule').toList();
    expect(custom, [
      {
        'clash_mode': 'Rule',
        'domain_suffix': 'www.example.com',
        'outbound': proxyTag,
      },
      {
        'clash_mode': 'Rule',
        'domain_suffix': 'example.com',
        'outbound': directTag,
      },
      {'clash_mode': 'Rule', 'ip_cidr': '192.168.1.2/32', 'outbound': proxyTag},
      {
        'clash_mode': 'Rule',
        'ip_cidr': '2001:db8::1/128',
        'outbound': directTag,
      },
    ]);
    expect(
      routes.indexOf(custom.last),
      lessThan(routes.indexWhere((r) => r['ip_is_private'] == true)),
    );

    final dns = config['dns']['rules'] as List;
    expect(
      [
        for (final rule in dns)
          if (rule['domain_suffix'] != null)
            (rule['domain_suffix'], rule['server']),
      ],
      [('www.example.com', 'dns-remote'), ('example.com', 'dns-local')],
    );
    expect(dns.last['rule_set'], isNotNull);
  });

  test('国内、局域网及指定直连目标在嗅探前直连, 代理规则和广告拦截优先', () {
    Map<String, dynamic> config(
      List<SiteRule> sites, {
      bool blockAds = false,
    }) => buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      siteRules: sites,
      blockAds: blockAds,
    );
    Map<String, dynamic> early(Map<String, dynamic> config) {
      final rules = config['route']['rules'] as List;
      final index = rules.indexWhere((r) => r['type'] == 'logical');
      final sniffIndex = rules.indexWhere((r) => r['action'] == 'sniff');
      expect(index, lessThan(sniffIndex));
      expect(rules[sniffIndex], {'action': 'sniff', 'timeout': '100ms'});
      expect(
        rules.indexWhere((r) => r['port'] == 53),
        lessThan(index),
        reason: '直接发给国内 DNS 的查询仍要拦下',
      );
      return rules[index];
    }

    final plain = config(const [
      SiteRule(site: 'a.com', direct: true),
      SiteRule(site: '8.8.4.4', direct: true),
    ]);
    expect(early(plain), {
      'type': 'logical',
      'mode': 'and',
      'rules': [
        {'clash_mode': 'Rule'},
        {
          'type': 'logical',
          'mode': 'or',
          'rules': [
            {
              'rule_set': ['geosite-cn', 'geoip-cn'],
            },
            {
              'ip_is_private': true,
              'ip_cidr': ['8.8.4.4/32'],
              'domain_suffix': ['a.com'],
            },
          ],
        },
      ],
      'outbound': directTag,
    });
    expect(plain['dns']['reverse_mapping'], isTrue);

    final proxied = config(const [
      SiteRule(site: 'a.cn', direct: false),
      SiteRule(site: '1.2.3.4', direct: false),
    ], blockAds: true);
    expect((early(proxied)['rules'] as List).skip(2), [
      {'rule_set': 'geosite-category-ads-all', 'invert': true},
      {
        'ip_cidr': ['1.2.3.4/32'],
        'invert': true,
      },
      {
        'domain_suffix': ['a.cn'],
        'invert': true,
      },
    ]);
    expect(proxied['dns']['reverse_mapping'], isTrue);
  });

  test('DNS 开启持久化缓存、乐观缓存与合理超时, 不使用 1.14 已废弃字段', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    final dns = config['dns'] as Map<String, dynamic>;
    final cacheFile =
        config['experimental']['cache_file'] as Map<String, dynamic>;
    expect(dns['timeout'], '5s');
    expect(dns['cache_capacity'], 4096);
    expect(dns['optimistic'], {'enabled': true, 'timeout': '1d'});
    expect(dns['reverse_mapping'], isTrue);
    expect(dns.containsKey('independent_cache'), isFalse);
    expect(cacheFile, {'enabled': true, 'store_dns': true});
    expect(cacheFile.containsKey('store_rdrc'), isFalse);
  });

  test('国内域名交给系统解析, 节点自己的域名仍用加密查询', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
    );
    final types = {
      for (final server in config['dns']['servers'] as List)
        server['tag']: server['type'],
    };
    expect(types[(config['dns']['rules'] as List).last['server']], 'local');
    expect(types[config['route']['default_domain_resolver']], 'https');
  });

  test('只在用户指定了 IPv6 网址时配 IPv6 地址, 并拒绝其他公网 IPv6', () {
    Map<String, dynamic> config(List<SiteRule> sites) => buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      siteRules: sites,
    );
    const ipv4 = SiteRule(site: '1.2.3.4', direct: true);

    final plain = config(const [ipv4]);
    expect(plain['inbounds'][0]['address'], ['172.19.0.1/30']);
    expect(
      (plain['route']['rules'] as List).where((r) => r['type'] == 'logical'),
      hasLength(1),
      reason: '只剩国内地址提前直连的那条',
    );

    final custom = config(const [
      SiteRule(site: '2001:db8::1', direct: true),
      ipv4,
    ]);
    expect(custom['inbounds'][0]['address'], [
      '172.19.0.1/30',
      'fdfe:dcba:9876::1/126',
    ]);
    final rules = custom['route']['rules'] as List;
    final reject = rules.firstWhere((r) => r['type'] == 'logical');
    expect(
      rules.indexOf(reject),
      lessThan(rules.indexWhere((r) => r['action'] == 'sniff')),
    );
    expect(reject, {
      'type': 'logical',
      'mode': 'and',
      'rules': [
        {'ip_version': 6},
        {'ip_is_private': true, 'invert': true},
        {
          'ip_cidr': ['2001:db8::1/128'],
          'invert': true,
        },
      ],
      'action': 'reject',
      'no_drop': true,
    });
  });

  test('IPv4 映射地址按内核实际收到的 IPv4 匹配，不作为域名解析', () {
    final config = buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      siteRules: const [SiteRule(site: '::ffff:c000:201', direct: false)],
    );
    final rules = config['route']['rules'] as List;
    final rule = rules.singleWhere((r) => r['clash_mode'] == 'Rule');
    expect(rule['ip_cidr'], '192.0.2.1/32');
    expect(rule['outbound'], proxyTag);
    expect(
      (config['dns']['rules'] as List).any((r) => r['domain_suffix'] != null),
      isFalse,
    );
  });

  test('广告拦截: 默认不加载名单, 开启后排在自己指定的规则之后, 默认规则之前', () {
    Map<String, dynamic> config({required bool blockAds}) => buildConfig(
      nodes: parseNodes('hy2://a@x.com'),
      selected: autoTag,
      mode: RouteMode.rule,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 'secret',
      siteRules: const [SiteRule(site: 'example.com', direct: true)],
      blockAds: blockAds,
    );
    const ads = 'geosite-category-ads-all';
    List<Object?> ruleSets(Map<String, dynamic> config) => [
      for (final set in config['route']['rule_set']) set['initial_path'],
    ];
    final off = config(blockAds: false);
    expect(ruleSets(off), [
      'rule-sets/geosite-cn.srs',
      'rule-sets/geoip-cn.srs',
    ]);
    expect('$off', isNot(contains(ads)));

    final on = config(blockAds: true);
    expect(ruleSets(on), contains('rule-sets/$ads.srs'));
    for (final rules in [on['route']['rules'], on['dns']['rules']]) {
      final list = rules as List;
      final index = list.indexWhere((r) => r['rule_set'] == ads);
      expect(list[index]['clash_mode'], 'Rule');
      expect(list[index].containsKey('outbound'), isFalse);
      expect(
        list.indexWhere((r) => r['domain_suffix'] == 'example.com'),
        lessThan(index),
      );
      expect(index, lessThan(list.length - 1));
    }
  });

  test('分流名单先用本地文件，运行期间经代理从对应仓库更新并缓存', () {
    for (final mode in RouteMode.values) {
      final config = buildConfig(
        nodes: parseNodes('hy2://demo@node.example'),
        selected: autoTag,
        mode: mode,
        clashAddress: '127.0.0.1:9797',
        clashSecret: 'sample',
        blockAds: true,
      );
      expect(config['experimental']['cache_file']['enabled'], isTrue);
      final sets = config['route']['rule_set'] as List;
      expect(sets, hasLength(3));
      for (final set in sets) {
        final tag = set['tag'];
        final source = tag == 'geoip-cn' ? 'sing-geoip' : 'sing-geosite';
        expect(set['type'], 'remote');
        expect(set['format'], 'binary');
        expect(set['initial_path'], 'rule-sets/$tag.srs');
        expect(
          set['url'],
          'https://raw.githubusercontent.com/SagerNet/$source/rule-set/$tag.srs',
        );
        expect(set['http_client'], {'detour': proxyTag});
        expect(set['update_interval'], '1d');
        expect(set.containsKey('path'), isFalse);
      }
    }
  });

  test('生成时只省略空 direct 引用，不改写原节点和其他依赖', () {
    final nodes = parseNodes(
      '[{"type":"http","server":"a.com","detour":"direct"},'
      '{"type":"http","server":"b.com","detour":"other"}]',
    );
    for (final config in [
      buildConfig(
        nodes: nodes,
        selected: autoTag,
        mode: RouteMode.rule,
        clashAddress: '127.0.0.1:9797',
        clashSecret: 's',
      ),
      buildTestConfig(
        nodes: nodes,
        clashAddress: '127.0.0.1:9797',
        clashSecret: 's',
      ),
    ]) {
      final outputs = {for (final out in config['outbounds']) out['tag']: out};
      expect(outputs[nodes.first.id].containsKey('detour'), isFalse);
      expect(outputs[nodes.last.id]['detour'], 'other');
    }
    expect(nodes.first.outbound['detour'], directTag);
  });

  test('测试用的配置不建 tun, 不加载规则集, 每个节点都能测', () {
    final nodes = parseNodes('hy2://a@x.com#one\nhy2://b@y.com#two');
    final config = buildTestConfig(
      nodes: nodes,
      clashAddress: '127.0.0.1:9797',
      clashSecret: 's',
    );
    final ids = [for (final node in nodes) node.id];
    expect(config['dns']['timeout'], '5s');
    expect([for (final item in config['inbounds']) item['type']], ['mixed']);
    expect([for (final out in config['outbounds']) out['tag']], ids);
    expect(config['route'].containsKey('rule_set'), isFalse);
    expect([
      for (final rule in config['route']['rules']) rule['outbound'],
    ], ids);
    expect(config['experimental'].containsKey('cache_file'), isFalse);
  });
}
