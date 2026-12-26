// 流量去向: 把内核不断给出的活动连接按网址和去向合并, 连接结束后仍然保留.
import '../config/singbox_config.dart';
import '../core/clash_api.dart';

/// 走直连的原因.
enum DirectReason { mode, siteRule, lan, china }

/// [nodeId] 是代理用的节点, 直连时为 null, 此时 [direct] 有值.
typedef SiteFlow = ({
  String site,
  String? nodeId,
  DirectReason? direct,
  int bytes,
});

class FlowLog {
  /// 每条活动连接上次读到的字节数.
  var _seen = <String, int>{};
  final _flows = <SiteFlow>[];

  /// 新的排在最前, 已有的只更新流量, 不挪位置.
  List<SiteFlow> get flows => List.unmodifiable(_flows);

  void update(List<Connection> connections) {
    final seen = <String, int>{};
    for (final connection in connections) {
      seen[connection.id] = connection.bytes;
      final added = connection.bytes - (_seen[connection.id] ?? 0);
      final isDirect = connection.outbound == directTag;
      final nodeId = isDirect ? null : connection.outbound;
      final direct = isDirect ? _directReason(connection.rule) : null;
      final index = _flows.indexWhere(
        (flow) =>
            flow.site == connection.site &&
            flow.nodeId == nodeId &&
            flow.direct == direct,
      );
      final flow = (
        site: connection.site,
        nodeId: nodeId,
        direct: direct,
        bytes: added + (index < 0 ? 0 : _flows[index].bytes),
      );
      if (index < 0) {
        _flows.insert(0, flow);
      } else {
        _flows[index] = flow;
      }
    }
    _seen = seen;
  }
}

/// [rule] 是内核对命中规则的描述, 形如 `rule_set=[geosite-cn geoip-cn] => route(direct)`.
DirectReason _directReason(String rule) {
  if (rule.contains('domain_suffix=') || rule.contains('ip_cidr=')) {
    return DirectReason.siteRule;
  }
  if (rule.contains('ip_is_private=')) return DirectReason.lan;
  if (rule.contains('rule_set=')) return DirectReason.china;
  return DirectReason.mode;
}
