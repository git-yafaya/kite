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
}
