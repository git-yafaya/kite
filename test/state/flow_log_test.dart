import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/vpn_channel.dart';
import 'package:kite/state/flow_log.dart';

FlowDelta _delta(
  String site,
  int bytes, {
  String outbound = 'n1',
  String rule = '',
}) => (site: site, outbound: outbound, rule: rule, bytes: bytes);

void main() {
  test('同一网址同一去向累加, 连接结束后保留, 位置不变', () {
    final log = FlowLog();
    final first = log.update([_delta('a.com', 10), _delta('b.com', 1)]);
    log.update([
      _delta('a.com', 5),
      _delta('a.com', 100, rule: 'clash_mode=Global'),
    ]);
    final flows = log.update([_delta('a.com', 20)]);
    expect(first.last.bytes, 10);
    expect(
      [for (final flow in flows) (flow.site, flow.bytes)],
      [('b.com', 1), ('a.com', 135)],
    );
  });

  test('换了去向另起一行, 直连按命中的规则给出原因', () {
    final flows = FlowLog().update([
      _delta('a.com', 1),
      _delta('a.com', 1, outbound: 'n2'),
      for (final rule in [
        'ip_is_private=true',
        'rule_set=[geosite-cn geoip-cn]',
        'clash_mode=Rule domain_suffix=a.com',
        'clash_mode=Direct',
      ])
        _delta('a.com', 1, outbound: 'direct', rule: rule),
    ]);
    expect(
      [for (final flow in flows.reversed) (flow.nodeId, flow.direct)],
      [
        ('n1', null),
        ('n2', null),
        (null, DirectReason.lan),
        (null, DirectReason.china),
        (null, DirectReason.siteRule),
        (null, DirectReason.mode),
      ],
    );
  });

  test('真实 sing-box v1.14.12 嗅探前分级规则与各类取反子句零误判', () {
    final cases = <(String, DirectReason)>[
      // 1. 嗅探前/后用户指定直连（含排除更具体的代理子域名、多个代理 IP/域名、域名包含 invert 单词等）
      (
        'domain_suffix=a.com ip_cidr=8.8.4.4/32 clash_mode=Rule => route(direct)',
        DirectReason.siteRule,
      ),
      (
        'domain_suffix=example.com ip_cidr=2001:db8::1/128 clash_mode=Rule && !(ip_cidr=[192.168.1.2/32 1.2.3.4/32]) && !(domain_suffix=[www.example.com a.cn]) => route(direct)',
        DirectReason.siteRule,
      ),
      (
        'domain_suffix=direct.example.com clash_mode=Rule => route(direct)',
        DirectReason.siteRule,
      ),
      ('domain_suffix=invert.com clash_mode=Rule', DirectReason.siteRule),
      ('ip_cidr=2001:db8::1/128 clash_mode=Rule', DirectReason.siteRule),
      // 2. 嗅探前局域网直连（含排除代理 IP 与代理域名，绝不被 !(ip_cidr=...) / !(domain_suffix=...) 误判为 siteRule）
      ('ip_is_private=true clash_mode=Rule => route(direct)', DirectReason.lan),
      (
        'ip_is_private=true clash_mode=Rule && !(ip_cidr=[192.168.1.2/32 1.2.3.4/32]) && !(domain_suffix=[www.example.com a.cn]) => route(direct)',
        DirectReason.lan,
      ),
      (
        'ip_is_private=true clash_mode=Rule && !(ip_cidr=192.168.1.2/32) && !(domain_suffix=[a.cn b.cn])',
        DirectReason.lan,
      ),
      // 3. 嗅探前国内名单直连（含排除广告名单、代理 IP 与代理域名，以及 !field / invert 写法）
      (
        'clash_mode=Rule rule_set=[geosite-cn geoip-cn] => route(direct)',
        DirectReason.china,
      ),
      (
        'clash_mode=Rule rule_set=[geosite-cn geoip-cn] && !(rule_set=geosite-category-ads-all) && !(ip_cidr=[192.168.1.2/32 1.2.3.4/32]) && !(domain_suffix=[www.example.com a.cn]) => route(direct)',
        DirectReason.china,
      ),
      (
        'clash_mode=Rule && rule_set=[geosite-cn geoip-cn] && !ip_cidr=[1.2.3.4/32 5.6.7.8/32] && !domain_suffix=a.cn',
        DirectReason.china,
      ),
      (
        'clash_mode=Rule && rule_set=[geosite-cn geoip-cn] && domain_suffix=a.cn invert=true',
        DirectReason.china,
      ),
      // 4. 直连模式（及仅含源地址或取反排除的场景）
      ('clash_mode=Direct => route(direct)', DirectReason.mode),
      ('source_ip_cidr=192.168.1.0/24 clash_mode=Direct', DirectReason.mode),
    ];

    for (final (index, (rule, expected)) in cases.indexed) {
      final flow = FlowLog().update([
        _delta('site-$index.example', 1, outbound: 'direct', rule: rule),
      ]).single;
      expect(flow.direct, expected, reason: rule);
    }
  });
}
