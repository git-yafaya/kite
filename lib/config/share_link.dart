// 分享链接 (hysteria2://, vless://) 解析成节点. 不支持的写法抛 FormatException, 不猜着生成.
import 'hysteria2.dart';
import 'node.dart';
import 'port.dart';

/// sing-box 没有对应能力的链接参数. 忽略它们会悄悄降低安全性或连不上, 所以直接拒绝.
const _unsupportedHysteria2Params = {'pinSHA256', 'ech'};

const _vlessParams = {
  'encryption',
  'security',
  'type',
  'flow',
  'fp',
  'sni',
  'host',
  'path',
  'alpn',
};

/// 内核认识的 uTLS 指纹 (与 sing-box option/tls.go OutboundUTLSOptions 一致).
const _fingerprints = {
  'chrome_psk',
  'chrome_psk_shuffle',
  'chrome_padding_psk_shuffle',
  'chrome_pq',
  'chrome_pq_psk',
  'chrome',
  'firefox',
  'edge',
  'safari',
  '360',
  'qq',
  'ios',
  'android',
  'random',
  'randomized',
};

const _wsEarlyDataHeader = 'Sec-WebSocket-Protocol';
const _maxEarlyData = 65535;
final _digits = RegExp(r'^\d+$');

// Uri.parse 不认 "443,5000-6000" 这种多端口写法, 所以自己拆.
final _pattern = RegExp(
  r'^([a-z][a-z0-9+.-]*)://(?:([^@/?#]*)@)?(\[[^\]]+\]|[^:/?#\[\]]+)(?::([\d,-]+))?/?(?:\?([^#]*))?(?:#(.*))?$',
  caseSensitive: false,
);

typedef _Link = ({
  String user,
  String host,
  String ports,
  Map<String, String> params,
  String name,
});

Node parseShareLink(String text) {
  // 节点名常常直接写中文, 而 Uri 的解码只收 ASCII, 先统一编码.
  final ascii = text.replaceAllMapped(
    RegExp(r'[^\x00-\x7f]+'),
    (match) => Uri.encodeComponent(match[0]!),
  );
  final match = _pattern.firstMatch(ascii);
  if (match == null) throw const FormatException('链接格式有误');

  final _Link link;
  try {
    final host = match[3]!.replaceAll(RegExp(r'[\[\]]'), '');
    // IPv6 里的 %wlan0 是接口名。缺主机时正则会把用户信息当成主机，不能交给 DNS。
    final address = host.contains(':') ? host : Uri.decodeComponent(host);
    if (address.contains(RegExp(r'[@\s]'))) {
      throw const FormatException('链接格式有误');
    }
    link = (
      user: Uri.decodeComponent(match[2] ?? ''),
      host: host,
      ports: match[4] ?? '443',
      params: Uri.splitQueryString(match[5] ?? ''),
      name: Uri.decodeComponent(match[6] ?? ''),
    );
  } on ArgumentError {
    throw const FormatException('链接里的百分号编码有误');
  }

  final scheme = match[1]!.toLowerCase();
  return Node.create(
    name: link.name,
    outbound: switch (scheme) {
      'hysteria2' || 'hy2' => _hysteria2(link),
      'vless' => _vless(link),
      _ => throw FormatException('不支持 $scheme:// 链接'),
    },
  );
}

Map<String, dynamic> _hysteria2(_Link link) {
  final params = link.params;
  for (final param in _unsupportedHysteria2Params) {
    if (params.containsKey(param)) throw FormatException('不支持链接参数 $param');
  }
  final insecure = switch (params['insecure']) {
    null || '' || '0' || 'false' => false,
    '1' || 'true' => true,
    final value => throw FormatException('不支持 insecure=$value'),
  };
  final obfs = params['obfs'];
  final alpn = _parseAlpn(params['alpn']);
  return Hysteria2Fields(
    server: link.host,
    // mport 是端口跳跃范围. 内核有了 server_ports 就不再用单个端口.
    ports: switch (params['mport']) {
      null || '' => link.ports,
      final mport => mport,
    },
    password: link.user,
    sni: params['sni'] ?? '',
    insecure: insecure,
    obfs: parseObfs(obfs == 'none' ? '' : (obfs ?? '')),
    obfsPassword: params['obfs-password'] ?? '',
  ).applyTo(
    alpn.isEmpty
        ? const {}
        : {
            'tls': {'alpn': alpn},
          },
  );
}

/// 只支持 TLS + WebSocket (含 ?ed=N 0-RTT 早期数据).
Map<String, dynamic> _vless(_Link link) {
  final params = link.params;
  for (final param in params.keys) {
    if (!_vlessParams.contains(param)) {
      throw FormatException('不支持 vless 参数 $param');
    }
  }
  void only(String param, String supported, String missing) {
    final value = params[param] ?? missing;
    if (value != supported) {
      throw FormatException('不支持 vless 的 $param=$value');
    }
  }

  only('security', 'tls', 'none');
  only('type', 'ws', 'tcp');
  only('encryption', 'none', 'none');
  only('flow', '', '');

  if (link.user.isEmpty) throw const FormatException('vless 链接缺少 UUID');
  final port = parsePort(link.ports);
  final (:path, :maxEarlyData) = _parseVlessPath(params['path'] ?? '/');
  final sni = switch (params['sni']) {
    null || '' => null,
    final value => value,
  };
  final host = switch (params['host']) {
    null || '' => null,
    final value => value,
  };
  final fingerprint = switch (params['fp']) {
    null || '' => null,
    final value when _fingerprints.contains(value) => value,
    final value => throw FormatException('不支持 vless 的 fp=$value'),
  };
  final alpn = _parseAlpn(params['alpn']);
  if (alpn.any((protocol) => protocol != 'http/1.1')) {
    throw FormatException('不支持 vless ws 的 alpn=${params['alpn']}');
  }

  return {
    'type': 'vless',
    'server': link.host,
    'server_port': port,
    'uuid': link.user,
    'tls': {
      'enabled': true,
      'server_name': ?sni,
      if (alpn.isNotEmpty) 'alpn': alpn,
      if (fingerprint != null)
        'utls': {'enabled': true, 'fingerprint': fingerprint},
    },
    'transport': {
      'type': 'ws',
      'path': path,
      if (host != null) 'headers': {'Host': host},
      if (maxEarlyData != null) ...{
        'max_early_data': maxEarlyData,
        'early_data_header_name': _wsEarlyDataHeader,
      },
    },
  };
}

List<String> _parseAlpn(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  final items = [for (final part in raw.split(',')) part.trim()];
  if (items.any((item) => item.isEmpty)) {
    throw FormatException('不支持 alpn=$raw');
  }
  return items;
}

({String path, int? maxEarlyData}) _parseVlessPath(String rawPath) {
  final question = rawPath.indexOf('?');
  if (question < 0) {
    return (path: rawPath.isEmpty ? '/' : rawPath, maxEarlyData: null);
  }
  final cleanPath = question == 0 ? '/' : rawPath.substring(0, question);
  final query = rawPath.substring(question + 1);
  if (!query.startsWith('ed=') || query.contains('&') || query.contains('?')) {
    throw FormatException('不支持 vless path 参数 $query');
  }
  final edText = query.substring(3);
  final ed = _digits.hasMatch(edText) ? int.tryParse(edText) : null;
  if (ed == null || ed < 1 || ed > _maxEarlyData) {
    throw FormatException('vless 早期数据 ed 应为 1 到 $_maxEarlyData 的整数');
  }
  return (path: cleanPath, maxEarlyData: ed);
}
