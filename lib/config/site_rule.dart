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

  /// 比较内核实际使用的地址，保留用户输入的写法。
  bool sameSite(SiteRule other) {
    if (site == other.site) return true;
    if (!site.contains(':') && !other.site.contains(':')) return false;
    final a = _address(site);
    final b = _address(other.site);
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String? get mappedIPv4 {
    if (!site.contains(':')) return null;
    final address = _address(site);
    return address != null && address.length == 4 ? address.join('.') : null;
  }

  Map<String, dynamic> toJson() => {'site': site, 'direct': direct};
}

final _domain = RegExp(r'^[a-z0-9_-]+(\.[a-z0-9_-]+)*\.[a-z][a-z0-9-]*$');
final _ipRange = RegExp(r'^([^/]+)/\d+$');

/// 粘贴整条链接时只取域名或 IP. 认不出来, 或者是 IP 段时抛 FormatException.
String parseSite(String text) {
  final trimmed = text.trim();
  if (isIp(trimmed)) return trimmed;
  // 查询参数也可能带有完整链接，只看外层网址是否已经指定了主机。
  final uri = Uri.tryParse(trimmed);
  final host = uri != null && uri.hasAuthority
      ? uri.host
      : Uri.tryParse('//$trimmed')?.host;
  final prefix = _ipRange.firstMatch(trimmed)?.group(1);
  if (host == null ||
      prefix != null && isIp(prefix) ||
      !isIp(host) && !_domain.hasMatch(host)) {
    throw const FormatException('请填写网址或 IP，如 example.com');
  }
  return host;
}

bool isIp(String text) => _address(text) != null;

bool isIpv6(String text) => text.contains(':') && isIp(text);

List<int>? _address(String text) {
  try {
    if (!text.contains(':')) return Uri.parseIPv4Address(text);
    final bytes = Uri.parseIPv6Address(text);
    // sing-box 会把 ::ffff:0:0/96 下的映射地址还原成 IPv4。
    if (bytes[10] == 0xff &&
        bytes[11] == 0xff &&
        bytes.take(10).every((b) => b == 0)) {
      return bytes.sublist(12);
    }
    return bytes;
  } on FormatException {
    return null;
  }
}
