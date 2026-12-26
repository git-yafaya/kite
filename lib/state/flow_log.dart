// 流量去向: 按网址和实际去向累计本次查看期间的字节数。
import '../config/singbox_config.dart';
import '../core/vpn_channel.dart';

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
  final _flows = <(String, String?, DirectReason?), SiteFlow>{};

  /// 新的排在最前, 已有的只更新流量, 不挪位置.
  List<SiteFlow> update(List<FlowDelta> changes) {
    for (final change in changes) {
      final isDirect = change.outbound == directTag;
      final nodeId = isDirect ? null : change.outbound;
      final direct = isDirect ? _directReason(change.rule) : null;
      final key = (change.site, nodeId, direct);
      _flows[key] = (
        site: change.site,
        nodeId: nodeId,
        direct: direct,
        bytes: change.bytes + (_flows[key]?.bytes ?? 0),
      );
    }
    return List.unmodifiable(_flows.values.toList().reversed);
  }
}

/// [rule] 是内核对命中规则的描述, 形如 `rule_set=[geosite-cn geoip-cn]`.
DirectReason _directReason(String rule) {
  if (rule.contains('domain_suffix=') || rule.contains('ip_cidr=')) {
    return DirectReason.siteRule;
  }
  if (rule.contains('ip_is_private=')) return DirectReason.lan;
  if (rule.contains('rule_set=')) return DirectReason.china;
  return DirectReason.mode;
}
