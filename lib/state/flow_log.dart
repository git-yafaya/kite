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

final _siteRuleField = RegExp(
  r'(?:^|[\s(])(?:domain(?:_suffix|_keyword|_regex)?|ip_cidr)=',
);
final _privateIpField = RegExp(r'(?:^|[\s(])ip_is_private=');
final _ruleSetField = RegExp(r'(?:^|[\s(])rule_set=');
final _logicalOp = RegExp(r'\s*(?:&&|\|\|)\s*');
final _invertToken = RegExp(r'(?:^|\s)invert(?:=true)?(?:\s|$)');

/// [rule] 是内核 `Rule.String()` 对命中规则的描述, 可能带有 `!(...)` 等排除子句及 ` => route(direct)` 尾缀.
DirectReason _directReason(String rule) {
  final actionIndex = rule.indexOf(' => ');
  final body = actionIndex >= 0 ? rule.substring(0, actionIndex) : rule;
  final positive = [
    for (final clause in _stripNegated(body).split(_logicalOp))
      if (clause.isNotEmpty && !_invertToken.hasMatch(clause)) clause,
  ].join(' ');
  if (_siteRuleField.hasMatch(positive)) return DirectReason.siteRule;
  if (_privateIpField.hasMatch(positive)) return DirectReason.lan;
  if (_ruleSetField.hasMatch(positive)) return DirectReason.china;
  return DirectReason.mode;
}

/// 剥离 `!(...)` 嵌套取反块与 `!field=...` / `!field=[a b]` 取反项, 避免反选代理规则干扰直连归因.
String _stripNegated(String rule) {
  final buffer = StringBuffer();
  var i = 0;
  while (i < rule.length) {
    if (rule.startsWith('!(', i)) {
      var depth = 1;
      i += 2;
      while (i < rule.length && depth > 0) {
        if (rule[i] == '(') {
          depth++;
        } else if (rule[i] == ')') {
          depth--;
        }
        i++;
      }
      continue;
    }
    if (rule[i] == '!' && (i == 0 || ' (\t'.contains(rule[i - 1]))) {
      i++;
      var bracketDepth = 0;
      while (i < rule.length &&
          (bracketDepth > 0 || !' )\t'.contains(rule[i]))) {
        if (rule[i] == '[') {
          bracketDepth++;
        } else if (rule[i] == ']' && bracketDepth > 0) {
          bracketDepth--;
        }
        i++;
      }
      continue;
    }
    buffer.write(rule[i]);
    i++;
  }
  return buffer.toString();
}
