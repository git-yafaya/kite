// Hysteria2 出站的表单字段, 与 sing-box 出站 JSON 互转. 格式不对时抛 FormatException.

/// 值即 sing-box 的 obfs.type, none 除外.
enum Obfs { none, salamander, gecko }

/// sing-quic 允许的 gecko 包大小上限.
const _maxGeckoPacketSize = 2048;
const _defaultGeckoMin = 512;
const _defaultGeckoMax = 1200;

class Hysteria2Fields {
  const Hysteria2Fields({
    this.server = '',
    this.ports = '443',
    this.password = '',
    this.sni = '',
    this.insecure = false,
    this.obfs = Obfs.none,
    this.obfsPassword = '',
    this.minPacketSize = '',
    this.maxPacketSize = '',
  });

  factory Hysteria2Fields.fromOutbound(Map<String, dynamic> outbound) {
    final tls = _read<Map<String, dynamic>>(outbound, 'tls') ?? const {};
    final obfs = _read<Map<String, dynamic>>(outbound, 'obfs') ?? const {};
    return Hysteria2Fields(
      server: _read<String>(outbound, 'server') ?? '',
      ports: _formatPorts(outbound),
      password: _read<String>(outbound, 'password') ?? '',
      sni: _read<String>(tls, 'server_name') ?? '',
      insecure: _read<bool>(tls, 'insecure') ?? false,
      obfs: parseObfs(_read<String>(obfs, 'type') ?? ''),
      obfsPassword: _read<String>(obfs, 'password') ?? '',
      minPacketSize: '${_read<int>(obfs, 'min_packet_size') ?? ''}',
      maxPacketSize: '${_read<int>(obfs, 'max_packet_size') ?? ''}',
    );
  }

  final String server;

  /// "443" 或 "443,5000-6000".
  final String ports;
  final String password;
  final String sni;
  final bool insecure;
  final Obfs obfs;
  final String obfsPassword;

  /// 仅 gecko 使用, 留空取内核默认值.
  final String minPacketSize;
  final String maxPacketSize;

  /// 解析表单约束。检查原始 JSON 时只校验，不用表单默认值覆盖 TLS 等字段。
  Map<String, dynamic> checkedServerFields() {
    if (server.isEmpty) throw const FormatException('请填写服务器地址');
    return {
      'server': server,
      ..._parsePorts(ports),
      if (obfs != Obfs.none) 'obfs': _obfsJson(),
    };
  }

  /// 写回 [base], 保留表单没有覆盖的字段.
  Map<String, dynamic> applyTo(Map<String, dynamic> base) {
    final outbound = {...base}
      ..remove('server_port')
      ..remove('server_ports')
      ..remove('obfs');
    final tls = {...?base['tls'] as Map<String, dynamic>?}
      ..remove('server_name')
      ..remove('insecure');
    return {
      ...outbound,
      'type': 'hysteria2',
      ...checkedServerFields(),
      'password': password,
      'tls': {
        ...tls,
        'enabled': true,
        if (sni.isNotEmpty) 'server_name': sni,
        if (insecure) 'insecure': true,
      },
    };
  }

  Map<String, dynamic> _obfsJson() {
    if (obfsPassword.isEmpty) throw const FormatException('请填写混淆密码');
    final json = <String, dynamic>{'type': obfs.name, 'password': obfsPassword};
    if (obfs != Obfs.gecko) return json;

    final min = _parsePacketSize(minPacketSize);
    final max = _parsePacketSize(maxPacketSize);
    if ((min ?? _defaultGeckoMin) > (max ?? _defaultGeckoMax)) {
      throw const FormatException('最小包大小不能超过最大包大小');
    }
    return {...json, 'min_packet_size': ?min, 'max_packet_size': ?max};
  }
}

Obfs parseObfs(String type) => switch (type) {
  '' => Obfs.none,
  'salamander' => Obfs.salamander,
  'gecko' => Obfs.gecko,
  _ => throw FormatException('不支持混淆类型 $type'),
};

T? _read<T>(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! T?) throw FormatException('$key 的类型有误');
  return value;
}

int? _parsePacketSize(String text) {
  if (text.isEmpty) return null;
  final size = int.tryParse(text);
  if (size == null || size < 1 || size > _maxGeckoPacketSize) {
    throw const FormatException('包大小应为 1 到 $_maxGeckoPacketSize 的整数');
  }
  return size;
}

/// 单个端口写成 server_port, 其余写成 server_ports. 内核要求每段都带冒号.
Map<String, dynamic> _parsePorts(String text) {
  final ranges = [
    for (final part in text.split(','))
      [for (final port in part.trim().split('-')) parsePort(port)],
  ];
  if (ranges.any((range) => range.length > 2 || range.first > range.last)) {
    throw FormatException('端口范围有误: $text');
  }
  if (ranges.length == 1 && ranges.single.length == 1) {
    return {'server_port': ranges.single.single};
  }
  return {
    'server_ports': [
      for (final range in ranges) '${range.first}:${range.last}',
    ],
  };
}

int parsePort(String text) {
  final port = int.tryParse(text);
  if (port == null || port < 1 || port > 65535) {
    throw FormatException('端口有误: $text');
  }
  return port;
}

String _formatPorts(Map<String, dynamic> outbound) {
  // sing-box 允许只有一项的数组直接写成字符串.
  final ranges = switch (outbound['server_ports']) {
    null => const <Object?>[],
    final List<Object?> list => list,
    final Object single => [single],
  };
  if (ranges.isEmpty) return '${_read<int>(outbound, 'server_port') ?? 443}';
  return [
    for (final range in ranges)
      if (range is! String)
        throw const FormatException('server_ports 的类型有误')
      else
        _formatRange(range),
  ].join(',');
}

String _formatRange(String range) {
  final ends = range.split(':');
  return ends.first == ends.last ? ends.first : ends.join('-');
}
