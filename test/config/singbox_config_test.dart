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
      final directIndex = list.indexWhere((r) => r['clash_mode'] == 'Direct');
      final firstRuleMode = list.indexWhere((r) => r['clash_mode'] == 'Rule');
      final globalIndex = list.indexWhere((r) => r['clash_mode'] == 'Global');
      final fallbackRuleSet = list.indexWhere(
        (r) => r.containsKey('rule_set') && r['clash_mode'] == null,
      );
      expect(directIndex, greaterThanOrEqualTo(0));
      expect(directIndex, lessThan(firstRuleMode));
      expect(globalIndex, greaterThanOrEqualTo(0));
      if (fallbackRuleSet >= 0) {
        expect(directIndex, lessThan(fallbackRuleSet));
        expect(globalIndex, lessThan(fallbackRuleSet));
      }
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
    final sniffIndex = routes.indexWhere((r) => r['action'] == 'sniff');
    final postSniff = routes.sublist(sniffIndex + 1);
    final custom = postSniff.where((r) => r['clash_mode'] == 'Rule').toList();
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
      postSniff.indexOf(custom.last),
      lessThan(postSniff.indexWhere((r) => r['ip_is_private'] == true)),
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

  test('嗅探前按 自定义直连 -> 局域网 -> 国内 三级快路径直连, 代理规则和广告拦截优先', () {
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
    List<Map<String, dynamic>> earlyRules(Map<String, dynamic> config) {
      final rules = (config['route']['rules'] as List)
          .cast<Map<String, dynamic>>();
      final directModeIndex = rules.indexWhere(
        (r) => r['clash_mode'] == 'Direct',
      );
      final sniffIndex = rules.indexWhere((r) => r['action'] == 'sniff');
      expect(rules[sniffIndex], {'action': 'sniff', 'timeout': '100ms'});
      expect(
        rules.indexWhere((r) => r['port'] == 53),
        lessThan(directModeIndex),
        reason: '直接发给国内 DNS 的查询仍要拦下',
      );
      expect(directModeIndex, lessThan(sniffIndex));
      return rules.sublist(directModeIndex + 1, sniffIndex);
    }

    // 无代理排除项与广告拦截时，直连 IP 与直连域名拆为两条独立扁平 DefaultRule，避免单规则多字段耦合。
    final plain = config(const [
      SiteRule(site: 'a.com', direct: true),
      SiteRule(site: '8.8.4.4', direct: true),
    ]);
    expect(earlyRules(plain), [
      {
        'clash_mode': 'Rule',
        'ip_cidr': ['8.8.4.4/32'],
        'outbound': directTag,
      },
      {
        'clash_mode': 'Rule',
        'domain_suffix': ['a.com'],
        'outbound': directTag,
      },
      {'clash_mode': 'Rule', 'ip_is_private': true, 'outbound': directTag},
      {
        'clash_mode': 'Rule',
        'rule_set': ['geosite-cn', 'geoip-cn'],
        'outbound': directTag,
      },
    ]);
    expect(plain['dns']['reverse_mapping'], isTrue);

    // 只有代理规则与开启广告拦截时：无第 1 级自定义直连，局域网与国内分级排除代理，国内额外排除广告名单。
    final proxied = config(const [
      SiteRule(site: 'a.cn', direct: false),
      SiteRule(site: '1.2.3.4', direct: false),
    ], blockAds: true);
    expect(earlyRules(proxied), [
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {'clash_mode': 'Rule', 'ip_is_private': true},
          {
            'ip_cidr': ['1.2.3.4/32'],
            'invert': true,
          },
          {
            'domain_suffix': ['a.cn'],
            'invert': true,
          },
        ],
        'outbound': directTag,
      },
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {
            'clash_mode': 'Rule',
            'rule_set': ['geosite-cn', 'geoip-cn'],
          },
          {'rule_set': 'geosite-category-ads-all', 'invert': true},
          {
            'ip_cidr': ['1.2.3.4/32'],
            'invert': true,
          },
          {
            'domain_suffix': ['a.cn'],
            'invert': true,
          },
        ],
        'outbound': directTag,
      },
    ]);
    expect(proxied['dns']['reverse_mapping'], isTrue);

    // 父域名直连 + 子域名代理：第 1 级必须排除更具体的代理子域名，且不被广告名单拦截。
    final subProxy = config(const [
      SiteRule(site: 'example.com', direct: true),
      SiteRule(site: 'www.example.com', direct: false),
    ], blockAds: true);
    expect(earlyRules(subProxy).first, {
      'type': 'logical',
      'mode': 'and',
      'rules': [
        {
          'clash_mode': 'Rule',
          'domain_suffix': ['example.com'],
        },
        {
          'domain_suffix': ['www.example.com'],
          'invert': true,
        },
      ],
      'outbound': directTag,
    });

    // 父域名代理 + 子域名直连：第 1 级不排除父域名，让更具体的直连子域名零等待直连。
    final subDirect = config(const [
      SiteRule(site: 'example.com', direct: false),
      SiteRule(site: 'direct.example.com', direct: true),
    ]);
    expect(earlyRules(subDirect).first, {
      'clash_mode': 'Rule',
      'domain_suffix': ['direct.example.com'],
      'outbound': directTag,
    });

    // 混合规则（直连 IP + 直连域名 + 代理子域名 + 无关代理域名 + 代理 IP + 广告拦截）：
    // 存在代理域名时，自定义直连 IP 延后至 sniff 之后，且局域网/国内快路径同步排除该直连 IP，
    // 防止客户端自带 DNS 缓存直连（Domain 为空）时未经嗅探 SNI 就被提前直连放走。
    final mixed = config(const [
      SiteRule(site: '1.2.3.4', direct: true),
      SiteRule(site: '192.168.1.50', direct: true),
      SiteRule(site: 'example.com', direct: true),
      SiteRule(site: 'secret.example.com', direct: false),
      SiteRule(site: 'other.org', direct: false),
      SiteRule(site: '9.9.9.9', direct: false),
    ], blockAds: true);
    expect(earlyRules(mixed), [
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {
            'clash_mode': 'Rule',
            'domain_suffix': ['example.com'],
          },
          {
            'ip_cidr': ['9.9.9.9/32'],
            'invert': true,
          },
          {
            'domain_suffix': ['secret.example.com'],
            'invert': true,
          },
        ],
        'outbound': directTag,
      },
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {'clash_mode': 'Rule', 'ip_is_private': true},
          {
            'ip_cidr': ['9.9.9.9/32', '192.168.1.50/32', '1.2.3.4/32'],
            'invert': true,
          },
          {
            'domain_suffix': ['secret.example.com', 'other.org'],
            'invert': true,
          },
        ],
        'outbound': directTag,
      },
      {
        'type': 'logical',
        'mode': 'and',
        'rules': [
          {
            'clash_mode': 'Rule',
            'rule_set': ['geosite-cn', 'geoip-cn'],
          },
          {'rule_set': 'geosite-category-ads-all', 'invert': true},
          {
            'ip_cidr': ['9.9.9.9/32', '192.168.1.50/32', '1.2.3.4/32'],
            'invert': true,
          },
          {
            'domain_suffix': ['secret.example.com', 'other.org'],
            'invert': true,
          },
        ],
        'outbound': directTag,
      },
    ]);

    // 旧数据若并存同一地址的普通 IPv4 与映射写法且去向冲突，按排序后最先命中的规则决定嗅探前去向。
    final legacyMapped = config(const [
      SiteRule(site: '192.0.2.1', direct: false),
      SiteRule(site: '::ffff:192.0.2.1', direct: true),
    ]);
    expect(
      earlyRules(legacyMapped).any((r) => r['ip_cidr'] != null),
      isFalse,
    );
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
      (plain['route']['rules'] as List).where((r) => r['action'] == 'reject'),
      isEmpty,
      reason: '未配置 IPv6 网址时不添加公网 IPv6 拒绝规则',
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
    final sniffIndex = rules.indexWhere((r) => r['action'] == 'sniff');
    final rule = rules
        .sublist(sniffIndex + 1)
        .singleWhere((r) => r['clash_mode'] == 'Rule');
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
    expect(config['dns']['cache_capacity'], 4096);
    expect(config['dns']['optimistic'], {'enabled': true, 'timeout': '1d'});
    expect([for (final item in config['inbounds']) item['type']], ['mixed']);
    expect([for (final out in config['outbounds']) out['tag']], ids);
    expect(config['route'].containsKey('rule_set'), isFalse);
    expect([
      for (final rule in config['route']['rules']) rule['outbound'],
    ], ids);
    expect(config['experimental'].containsKey('cache_file'), isFalse);
  });
}
