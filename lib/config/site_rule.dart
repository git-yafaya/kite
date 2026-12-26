// 自己指定的规则: 某个网址 (含子域名) 或 IP 走代理还是直连.

class SiteRule {
  const SiteRule({required this.site, required this.direct});

  SiteRule.fromJson(Map<String, dynamic> json)
    : site = json['site'] as String,
      direct = json['direct'] as bool;

  /// 域名或 IP, 已经过 [parseSite] 整理.
  final String site;

  /// 为 false 时走代理.
  final bool direct;

  Map<String, dynamic> toJson() => {'site': site, 'direct': direct};
}

final _domain = RegExp(r'^[a-z0-9_-]+(\.[a-z0-9_-]+)*\.[a-z][a-z0-9-]*$');
final _ipRange = RegExp(r'^[0-9a-fA-F.:]+/\d+$');

/// 粘贴整条链接时只取域名或 IP. 认不出来, 或者是 IP 段时抛 FormatException.
String parseSite(String text) {
  final trimmed = text.trim();
  final host = isIp(trimmed)
      ? trimmed
      : Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed')
            ?.host;
  if (host == null ||
      _ipRange.hasMatch(trimmed) ||
      !isIp(host) && !_domain.hasMatch(host)) {
    throw const FormatException('请填写网址或 IP，如 example.com');
  }
  return host;
}

bool isIp(String text) => _parses(Uri.parseIPv4Address, text) || isIpv6(text);

bool isIpv6(String text) => _parses(Uri.parseIPv6Address, text);

bool _parses(List<int> Function(String) parse, String text) {
  try {
    parse(text);
    return true;
  } on FormatException {
    return false;
  }
}
