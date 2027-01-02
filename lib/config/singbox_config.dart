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

/// DoH 闲置连接失效时要等请求超时才会重置连接池，缩短默认 10s 超时，同时留足本地系统 DNS 的 4×0.5s 重试窗口。
const _dnsTimeout = '5s';
const _dnsCacheCapacity = 4096;
const _dnsOptimisticTimeout = '1d';

/// 本地虚拟网卡首包通常数毫秒内到达；缩短默认 300ms 超时，减少服务端先发数据协议的首包等待。
const _sniffTimeout = '100ms';

/// 自动选路：默认容差 50ms 会忽略快 25~45ms 的优质节点，调至 20ms 兼顾灵敏度与无线抗抖动。
const _autoTestInterval = '2m';
const _autoTestToleranceMs = 20;
const _autoTestIdleTimeout = '20m';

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
  final sites = [
    for (final rule in siteRules)
      SiteRule(site: rule.mappedIPv4 ?? rule.site, direct: rule.direct),
  ];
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
        // 都要等超时, 期间同一域名的重试也一起等.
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
      'timeout': _dnsTimeout,
      'cache_capacity': _dnsCacheCapacity,
      // 记录过期后先立即返回旧结果并在后台刷新, 消除短 TTL 域名的重复解析等待.
      'optimistic': {'enabled': true, 'timeout': _dnsOptimisticTimeout},
      // 让 [_directBeforeSniff] 在嗅探前按刚解析的域名直接分流, 也补齐无 SNI 连接的域名.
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
      {
        'type': 'urltest',
        'tag': autoTag,
        'outbounds': nodeTags,
        'interval': _autoTestInterval,
        'tolerance': _autoTestToleranceMs,
        'idle_timeout': _autoTestIdleTimeout,
      },
      ..._nodeOutbounds(nodes),
      {'type': 'direct', 'tag': directTag},
    ],
    'route': {
      'rules': [
        ..._exitProxyRules(nodes),
        if (ipv6Sites.isNotEmpty) _rejectPublicIPv6(ipv6Sites),
        {'port': 53, 'action': 'hijack-dns'},
        {'clash_mode': directMode, 'outbound': directTag},
        ..._directBeforeSniff(ruleMode, sites, blockAds: blockAds),
        {'action': 'sniff', 'timeout': _sniffTimeout},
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
      // 持久化完整 DNS 缓存（替代 1.14 已废弃的 store_rdrc）, 重连或重载后零等待复用解析结果.
      'cache_file': {'enabled': true, 'store_dns': true},
      'clash_api': {
        'external_controller': clashAddress,
        'secret': clashSecret,
        'default_mode': mode.clashName,
      },
    },
  };
}

/// 国内、局域网及用户指定直连的目标在 sniff 之前按评估成本从低到高分级直连, 同时让每条规则的
/// Rule.String() 与流量去向归因一一对应. sniff 要先替服务器接受连接才能读到数据, 连不通的服务器也会显示已连上,
/// 同时连几台服务器再挑最快的应用会挑错, 然后一直等. 配合 reverse_mapping 让国内域名与直连域名（含海外 Anycast /
/// 双线 CDN）也提前直连, 指定走代理或需拦截广告的目标照旧处理.
List<Map<String, dynamic>> _directBeforeSniff(
  String ruleMode,
  List<SiteRule> sites, {
  required bool blockAds,
}) {
  // 旧数据可能并存同一地址的两种写法，按排序后最先命中的那条决定嗅探前去向。
  final effectiveSites = <SiteRule>[];
  for (final rule in sites) {
    if (!effectiveSites.any(rule.sameSite)) effectiveSites.add(rule);
  }
  final directAddresses = [
    for (final rule in effectiveSites)
      if (rule.direct && isIp(rule.site))
        '${rule.site}/${isIpv6(rule.site) ? 128 : 32}',
  ];
  final directDomains = [
    for (final rule in effectiveSites)
      if (rule.direct && !isIp(rule.site)) rule.site,
  ];
  final proxiedAddresses = [
    for (final rule in effectiveSites)
      if (!rule.direct && isIp(rule.site))
        '${rule.site}/${isIpv6(rule.site) ? 128 : 32}',
  ];
  final proxiedDomains = [
    for (final rule in effectiveSites)
      if (!rule.direct && !isIp(rule.site)) rule.site,
  ];
  // 更具体的代理子域名不能在嗅探前被上层直连父域名提前放行。
  final overridingProxiedDomains = [
    for (final proxied in proxiedDomains)
      if (directDomains.any((direct) => proxied.endsWith('.$direct'))) proxied,
  ];
  // 存在自定义代理域名时，自带 DNS 缓存的连接在嗅探前 Domain 为空，!domain_suffix 会判真；
  // 自定义直连 IP 须留到 sniff 识别 SNI/Host 之后按 sites 优先级裁决，同时防止被局域网/国内规则抢放。
  final deferDirectAddresses = proxiedDomains.isNotEmpty;
  final excludedByDefaultDirect = [
    ...proxiedAddresses,
    if (deferDirectAddresses) ...directAddresses,
  ];

  return [
    if (directAddresses.isNotEmpty && !deferDirectAddresses)
      _directRule({'clash_mode': ruleMode, 'ip_cidr': directAddresses}),
    if (directDomains.isNotEmpty)
      _directRule(
        {'clash_mode': ruleMode, 'domain_suffix': directDomains},
        excludeAddresses: proxiedAddresses,
        excludeDomains: overridingProxiedDomains,
      ),
    _directRule(
      {'clash_mode': ruleMode, 'ip_is_private': true},
      excludeAddresses: excludedByDefaultDirect,
      excludeDomains: proxiedDomains,
    ),
    _directRule(
      {
        'clash_mode': ruleMode,
        'rule_set': [_geositeCn, _geoipCn],
      },
      excludeAds: blockAds,
      excludeAddresses: excludedByDefaultDirect,
      excludeDomains: proxiedDomains,
    ),
  ];
}

Map<String, dynamic> _directRule(
  Map<String, dynamic> match, {
  bool excludeAds = false,
  List<String> excludeAddresses = const [],
  List<String> excludeDomains = const [],
}) {
  final exclusions = [
    if (excludeAds) {'rule_set': _geositeAds, 'invert': true},
    if (excludeAddresses.isNotEmpty)
      {'ip_cidr': excludeAddresses, 'invert': true},
    if (excludeDomains.isNotEmpty)
      {'domain_suffix': excludeDomains, 'invert': true},
  ];
  if (exclusions.isEmpty) return {...match, 'outbound': directTag};
  return {
    'type': 'logical',
    'mode': 'and',
    'rules': [match, ...exclusions],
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
    'timeout': _dnsTimeout,
    'cache_capacity': _dnsCacheCapacity,
    'optimistic': {'enabled': true, 'timeout': _dnsOptimisticTimeout},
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
