// 查节点的实际出口 IP: 经内核里带密码的本机代理, 从指定节点访问 Cloudflare, 由它返回看到的来源地址.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// country 是两位国家或地区代码.
typedef ExitIp = ({String ip, String country});

const _connectTimeout = Duration(seconds: 5);
const _responseTimeout = Duration(seconds: 5);

// 直接用 IPv4 地址: 不依赖 DNS, 查到的也是 IPv4 出口, 与 tun 里应用走的一致.
final _traceUrl = Uri.parse('https://1.1.1.1/cdn-cgi/trace');

/// 连不上, 超时或响应不对时返回 null.
Future<ExitIp?> fetchExitIp({
  required int proxyPort,
  required String user,
  required String password,
  Duration connectTimeout = _connectTimeout,
  Duration responseTimeout = _responseTimeout,
}) async {
  // 不同节点共用同一目标地址，但经代理用户名区分出站，每次必须独占一条短连接隧道。
  final client = HttpClient()
    ..connectionTimeout = connectTimeout
    ..idleTimeout = Duration.zero
    ..autoUncompress = false
    ..findProxy = (_) => 'PROXY $user:$password@127.0.0.1:$proxyPort';
  try {
    return await _fetch(client, connectTimeout, responseTimeout);
  } on TimeoutException {
    return null;
  } on IOException {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<ExitIp?> _fetch(
  HttpClient client,
  Duration connectTimeout,
  Duration responseTimeout,
) async {
  // getUrl 包含代理 CONNECT 拨号与远端 TLS 握手，单独限时避免失效节点拖满总超时。
  final request = await client.getUrl(_traceUrl).timeout(connectTimeout);
  request.persistentConnection = false;
  request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
  final response = await request.close().timeout(responseTimeout);
  if (response.statusCode != HttpStatus.ok) return null;
  return parseTrace(await utf8.decodeStream(response).timeout(responseTimeout));
}

/// 响应每行一个 key=value.
ExitIp? parseTrace(String body) {
  final fields = {
    for (final line in const LineSplitter().convert(body))
      if (line.split('=') case [final key, final value]) key: value,
  };
  final (ip, country) = (fields['ip'], fields['loc']);
  if (ip == null || country == null) return null;
  return (ip: ip, country: country);
}
