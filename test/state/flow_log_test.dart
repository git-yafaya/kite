import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/clash_api.dart';
import 'package:kite/state/flow_log.dart';

Connection _connection(
  String id,
  String site,
  int bytes, {
  String outbound = 'n1',
  String rule = 'final',
}) => (
  id: id,
  inbound: 'tun-in',
  site: site,
  outbound: outbound,
  rule: rule,
  bytes: bytes,
);

void main() {
  test('同一网址同一去向累加, 连接结束后保留, 位置不变', () {
    final log = FlowLog()
      ..update([_connection('1', 'a.com', 10), _connection('2', 'b.com', 1)])
      ..update([
        _connection('1', 'a.com', 15),
        _connection('3', 'a.com', 100, rule: 'clash_mode=Global => route'),
      ])
      ..update([_connection('3', 'a.com', 120)])
      ..update([]);
    expect(
      [for (final flow in log.flows) (flow.site, flow.bytes)],
      [('b.com', 1), ('a.com', 135)],
    );
  });

  test('换了去向另起一行, 直连按命中的规则给出原因', () {
    final log = FlowLog()..update([_connection('0', 'a.com', 1)]);
    for (final (id, rule) in [
      ('1', 'ip_is_private=true => route(direct)'),
      ('2', 'rule_set=[geosite-cn geoip-cn] => route(direct)'),
      ('3', 'clash_mode=Rule domain_suffix=a.com => route(direct)'),
      ('4', 'clash_mode=Direct => route(direct)'),
    ]) {
      log.update([_connection(id, 'a.com', 1, outbound: 'direct', rule: rule)]);
    }
    expect(
      [for (final flow in log.flows.reversed) (flow.nodeId, flow.direct)],
      [
        ('n1', null),
        (null, DirectReason.lan),
        (null, DirectReason.china),
        (null, DirectReason.siteRule),
        (null, DirectReason.mode),
      ],
    );
  });
}
