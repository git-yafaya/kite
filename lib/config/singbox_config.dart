// 按固定模板生成 sing-box 1.14 配置.
import 'node.dart';
import 'site_rule.dart';

const proxyTag = 'proxy';
const autoTag = 'auto';

/// 查出口 IP 用的本机代理端口. 用户名填节点 id 就从那个节点出去, 密码与 clash_api 相同.
const exitProxyPort = 9798;

/// 名称与 sing-box clash_mode 的取值一致.
enum RouteMode {
  rule('Rule'),
  global('Global'),
  direct('Direct');

  const RouteMode(this.clashName);

  final String clashName;
}

/// 哪些应用走代理.
enum AppScope { all, include, exclude }

/// Kite 自己始终在 "仅选中" 名单里: 名单为空时内核会当成不限制, 变成全部走代理.
const _ownPackage = 'com.yafaya.kite';

/// 只用来查出口 IP 的入站.
const exitProxyTag = 'exit-in';
const directTag = 'direct';
const _remoteDns = 'dns-remote';
const _localDns = 'dns-local';
const _nodeDns = 'dns-node';

/// 首次启动即使不能访问上游也使用随包名单。后续热更新和缓存由 libbox 负责。
const _geositeCn = 'geosite-cn';
const _geoipCn = 'geoip-cn';
const _geositeAds = 'geosite-category-ads-all';

/// [nodes] 不能为空. [selected] 是节点 id 或 [autoTag]. [scopedApps] 是 [appScope] 针对的包名.
Map<String, dynamic> buildConfig({
  required List<Node> nodes,
  required String selected,
  required RouteMode mode,
  required String clashAddress,
  required String clashSecret,
  AppScope appScope = AppScope.all,
  Set<String> scopedApps = const {},
  List<SiteRule> siteRules = const [],
  bool blockAds = false,
}) {
  final nodeTags = [for (final node in nodes) node.id];
  final ruleMode = RouteMode.rule.clashName;
  final globalMode = RouteMode.global.clashName;
  final directMode = RouteMode.direct.clashName;
  final sites = <SiteRule>[];
  for (final rule in siteRules) {
    final ipv4 = rule.mappedIPv4;
    if (ipv4 == null) {
      sites.add(rule);
    } else if (!siteRules.any((other) => other.site == ipv4)) {
      // 旧版同时保存两种写法时，内核只能命中普通 IPv4。升级不改变这个去向。
      sites.add(SiteRule(site: ipv4, direct: rule.direct));
    }
  }
  // 更具体的域名排在前面，指定了 example.com 后还能单独指定 www.example.com。
  sites.sort((a, b) => b.site.length.compareTo(a.site.length));
  final ipv6Sites = [
    for (final rule in sites)
      if (isIpv6(rule.site)) '${rule.site}/128',
  ];

  return {
    'dns': {
      'servers': [
        {
          'type': 'https',
          'tag': _remoteDns,
          'server': '1.1.1.1',
          'detour': proxyTag,
        },
        // 交给系统解析, 丢包会很快重发. 内核自己查的话, UDP 丢一个包或 HTTPS 长连接失效,
        // 都要等 10 秒, 期间同一域名的重试也一起等.
        {'type': 'local', 'tag': _localDns},
        _nodeDnsServer,
      ],
      'rules': [
        {'clash_mode': directMode, 'server': _localDns},
        {'clash_mode': globalMode, 'server': _remoteDns},
        // 直连的用国内 DNS, 走代理的用国外 DNS, 解析结果才和去向对得上.
        for (final rule in sites)
          if (!isIp(rule.site))
            {
              'clash_mode': ruleMode,
              'domain_suffix': rule.site,
              'server': rule.direct ? _localDns : _remoteDns,
            },
        // 回答 "不存在", 应用会马上放弃; 用 reject 的话次数多了内核会不回应, 应用要等到超时.
        if (blockAds)
          {
            'clash_mode': ruleMode,
            'rule_set': _geositeAds,
            'action': 'predefined',
            'rcode': 'NXDOMAIN',
          },
        // 内核只认规则里出现过的模式, 少了 Rule 就切不回规则模式.
        {'clash_mode': ruleMode, 'rule_set': _geositeCn, 'server': _localDns},
      ],
      'final': _remoteDns,
      // tun 会先在本地接受连接, 服务器没有 IPv6 出口时应用无法自动退回 IPv4.
      'strategy': 'ipv4_only',
      // 让 [_directBeforeSniff] 在识别域名之前就知道连接是去哪个网址.
      if (sites.any((rule) => !rule.direct && !isIp(rule.site)))
        'reverse_mapping': true,
    },
    'inbounds': [
      {
        'type': 'tun',
        'tag': 'tun-in',
        // 有 IPv6 地址时, 微信等应用会以为网络支持 IPv6, 优先去连 IPv6, 图片就加载不出来. 只在用户指定了 IPv6
        // 网址时才配. 不配也不会泄漏: 安卓会拦掉 VPN 没有配置的那一类地址.
        'address': [
          '172.19.0.1/30',
          if (ipv6Sites.isNotEmpty) 'fdfe:dcba:9876::1/126',
        ],
        'auto_route': true,
        // 默认的 mixed 会在 VPN 网卡上监听 TCP, 安卓建立 VPN 时偶尔把它清掉, 表现为已连接却打不开网页
        'stack': 'gvisor',
        if (appScope == AppScope.include)
          'include_package': [_ownPackage, ...scopedApps],
        if (appScope == AppScope.exclude) 'exclude_package': [...scopedApps],
      },
      _exitProxy(nodes, clashSecret),
    ],
    'outbounds': [
      {
        'type': 'selector',
        'tag': proxyTag,
        'outbounds': [autoTag, ...nodeTags],
        'default': selected,
        'interrupt_exist_connections': true,
      },
      {'type': 'urltest', 'tag': autoTag, 'outbounds': nodeTags},
      ..._nodeOutbounds(nodes),
      {'type': 'direct', 'tag': directTag},
    ],
    'route': {
      'rules': [
        ..._exitProxyRules(nodes),
        if (ipv6Sites.isNotEmpty) _rejectPublicIPv6(ipv6Sites),
        {'port': 53, 'action': 'hijack-dns'},
        {'clash_mode': directMode, 'outbound': directTag},
        _directBeforeSniff(ruleMode, [
          for (final rule in sites)
            if (!rule.direct) rule.site,
        ]),
        {'action': 'sniff'},
        {'protocol': 'dns', 'action': 'hijack-dns'},
        for (final rule in sites)
          {
            'clash_mode': ruleMode,
            if (isIp(rule.site))
              'ip_cidr': '${rule.site}/${isIpv6(rule.site) ? 128 : 32}'
            else
              'domain_suffix': rule.site,
            'outbound': rule.direct ? directTag : proxyTag,
          },
        // 应用自己解析域名时绕过上面的 DNS 拦截, 在这里拦.
        if (blockAds)
          {'clash_mode': ruleMode, 'rule_set': _geositeAds, 'action': 'reject'},
        {'ip_is_private': true, 'outbound': directTag},
        {'clash_mode': globalMode, 'outbound': proxyTag},
        {
          'rule_set': [_geositeCn, _geoipCn],
          'outbound': directTag,
        },
      ],
      'rule_set': [
        for (final tag in [_geositeCn, _geoipCn, if (blockAds) _geositeAds])
          _ruleSet(tag),
      ],
      'final': proxyTag,
      'auto_detect_interface': true,
      'default_domain_resolver': _nodeDns,
    },
    'experimental': {
      'cache_file': {'enabled': true},
      'clash_api': {
        'external_controller': clashAddress,
        'secret': clashSecret,
        'default_mode': mode.clashName,
      },
    },
  };
}

/// 国内和局域网地址在 sniff 之前就直连. sniff 要先替服务器接受连接才能读到数据, 连不通的服务器也会显示已连上,
/// 同时连几台服务器再挑最快的应用会挑错, 然后一直等. [proxied] 是用户指定走代理的网址, 照旧处理.
Map<String, dynamic> _directBeforeSniff(String ruleMode, List<String> proxied) {
  final addresses = [
    for (final site in proxied)
      if (isIp(site)) '$site/${isIpv6(site) ? 128 : 32}',
  ];
  final domains = [
    for (final site in proxied)
      if (!isIp(site)) site,
  ];
  return {
    'type': 'logical',
    'mode': 'and',
    'rules': [
      {'clash_mode': ruleMode},
      {'rule_set': _geoipCn, 'ip_is_private': true},
      if (addresses.isNotEmpty) {'ip_cidr': addresses, 'invert': true},
      if (domains.isNotEmpty) {'domain_suffix': domains, 'invert': true},
    ],
    'outbound': directTag,
  };
}

/// 只放行局域网和 [allowed]. tun 会先接受再去连, 所在网络没有 IPv6 时应用以为连上了, 随后又断开.
/// 放在 sniff 前面, 连接建立之前就拒绝.
Map<String, dynamic> _rejectPublicIPv6(List<String> allowed) => {
  'type': 'logical',
  'mode': 'and',
  'rules': [
    {'ip_version': 6},
    {'ip_is_private': true, 'invert': true},
    {'ip_cidr': allowed, 'invert': true},
  ],
  'action': 'reject',
  // 默认拒绝次数多了会改成不回应, 应用要等到超时.
  'no_drop': true,
};

Map<String, dynamic> _ruleSet(String tag) {
  final repo = tag == _geoipCn ? 'sing-geoip' : 'sing-geosite';
  return {
    'type': 'remote',
    'tag': tag,
    'format': 'binary',
    'initial_path': 'rule-sets/$tag.srs',
    'url': 'https://raw.githubusercontent.com/SagerNet/$repo/rule-set/$tag.srs',
    'http_client': {'detour': proxyTag},
    'update_interval': '1d',
  };
}

/// 未连接时测延迟和出口 IP 用的配置: 只有节点和查出口的入站, 不建 tun, 不加载分流规则.
Map<String, dynamic> buildTestConfig({
  required List<Node> nodes,
  required String clashAddress,
  required String clashSecret,
}) => {
  'dns': {
    'servers': [_nodeDnsServer],
    'strategy': 'ipv4_only',
  },
  'inbounds': [_exitProxy(nodes, clashSecret)],
  'outbounds': _nodeOutbounds(nodes),
  'route': {
    'rules': _exitProxyRules(nodes),
    'auto_detect_interface': true,
    'default_domain_resolver': _nodeDns,
  },
  'experimental': {
    'clash_api': {'external_controller': clashAddress, 'secret': clashSecret},
  },
};

/// 只解析节点自己的域名, 加密查询, 不让运营商看到或篡改.
const _nodeDnsServer = {
  'type': 'https',
  'tag': _nodeDns,
  'server': '223.5.5.5',
};

List<Map<String, dynamic>> _nodeOutbounds(List<Node> nodes) => [
  for (final node in nodes)
    {
      // Kite 的 direct 没有额外拨号参数。显式引用它能通过检查，但首次拨号会失败。
      for (final entry in node.outbound.entries)
        if (entry.key != 'detour' || entry.value != directTag)
          entry.key: entry.value,
      'tag': node.id,
    },
];

/// 查出口 IP 的入站, 用户名是节点 id.
Map<String, dynamic> _exitProxy(List<Node> nodes, String password) => {
  'type': 'mixed',
  'tag': exitProxyTag,
  'listen': '127.0.0.1',
  'listen_port': exitProxyPort,
  'users': [
    for (final node in nodes) {'username': node.id, 'password': password},
  ],
};

List<Map<String, dynamic>> _exitProxyRules(List<Node> nodes) => [
  for (final node in nodes)
    {'inbound': exitProxyTag, 'auth_user': node.id, 'outbound': node.id},
];
