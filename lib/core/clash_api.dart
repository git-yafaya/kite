// sing-box clash_api 的 HTTP 客户端: 切模式, 切节点, 测延迟, 实时流量, 活动连接, 日志.
import 'dart:convert';
import 'dart:io';

typedef Traffic = ({int up, int down});

/// 按严重程度从低到高.
enum LogLevel { info, warn, error }

typedef LogEntry = ({LogLevel level, String message});

/// [site] 是域名, 内核没认出域名时是 IP. [outbound] 是实际出去的出站 tag.
typedef Connection = ({
  String id,
  String inbound,
  String site,
  String outbound,
  String rule,
  int bytes,
});

class ClashApi {
  ClashApi({required this.address, required this.secret});

  /// 形如 127.0.0.1:9797.
  final String address;
  final String secret;

  static const _delayTimeout = Duration(seconds: 5);
  // shortcut: 内核只列还连着的连接, 比这更短的会漏掉; 要一条不漏得改用 libbox 的连接事件.
  static const _connectionsInterval = Duration(milliseconds: 200);

  final _client = HttpClient();

  Future<void> setMode(String mode) =>
      _request('PATCH', '/configs', body: {'mode': mode});

  Future<void> select(String group, String tag) =>
      _request('PUT', '/proxies/$group', body: {'name': tag});

  /// 分组当前实际选中的出站 tag.
  Future<String> selected(String group) async {
    final json = await _requestJson('/proxies/$group');
    return json['now'] as String;
  }

  /// 延迟毫秒数, 超时或连不上返回 null.
  Future<int?> delay(String tag) async {
    try {
      final json = await _requestJson(
        '/proxies/$tag/delay?timeout=${_delayTimeout.inMilliseconds}',
      );
      return json['delay'] as int;
    } on ClashApiException catch (error) {
      if (error.statusCode == HttpStatus.gatewayTimeout ||
          error.statusCode == HttpStatus.serviceUnavailable) {
        return null;
      }
      rethrow;
    }
  }

  /// 每秒一条, 单位为字节每秒.
  Stream<Traffic> traffic() =>
      _jsonLines('/traffic')
          .map((json) => (up: json['up'] as int, down: json['down'] as int));

  /// 内核启动或重载以来的总流量, 单位为字节.
  Future<Traffic> trafficTotal() async {
    final json = await _requestJson('/connections');
    return (up: json['uploadTotal'] as int, down: json['downloadTotal'] as int);
  }

  /// 每秒五份当前活动连接, 已经结束的不在内. 断开 VPN 时正常结束.
  Stream<List<Connection>> connections() async* {
    try {
      while (true) {
        final json = await _requestJson('/connections');
        yield [
          for (final item in json['connections'] as List)
            _connection(item as Map<String, dynamic>),
        ];
        await Future<void>.delayed(_connectionsInterval);
      }
    } on IOException {
      return;
    }
  }

  static Connection _connection(Map<String, dynamic> json) {
    final metadata = json['metadata'] as Map<String, dynamic>;
    final host = metadata['host'] as String;
    return (
      id: json['id'] as String,
      // 形如 tun/tun-in, 只留 tag.
      inbound: (metadata['type'] as String).split('/').last,
      site: host.isEmpty ? metadata['destinationIP'] as String : host,
      // 从节点往外层分组排, 第一个是实际出站.
      outbound: (json['chains'] as List).first as String,
      rule: json['rule'] as String,
      bytes: (json['upload'] as int) + (json['download'] as int),
    );
  }

  /// 订阅之后产生的日志, 不含更早的. 内核的 fatal 和 panic 也归入 error.
  Stream<LogEntry> logs() => _jsonLines('/logs?level=info').map(
    (json) => (
      level: switch (json['type']) {
        'info' => LogLevel.info,
        'warn' => LogLevel.warn,
        _ => LogLevel.error,
      },
      message: json['payload'] as String,
    ),
  );

  void close() => _client.close(force: true);

  /// 逐行读取持续推送的接口. 断开 VPN 时内核会直接掐断连接, 算正常结束.
  Stream<Map<String, dynamic>> _jsonLines(String path) async* {
    try {
      final response = await _send('GET', path);
      final lines = response
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        yield jsonDecode(line) as Map<String, dynamic>;
      }
    } on HttpException {
      return;
    }
  }

  Future<Map<String, dynamic>> _requestJson(String path) async =>
      jsonDecode(await _request('GET', path)) as Map<String, dynamic>;

  Future<String> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await _send(method, path, body: body);
    return utf8.decodeStream(response);
  }

  Future<HttpClientResponse> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final request = await _client.openUrl(
      method,
      Uri.parse('http://$address$path'),
    );
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    if (response.statusCode >= HttpStatus.badRequest) {
      final message = await utf8.decodeStream(response);
      throw ClashApiException('$method $path', response.statusCode, message);
    }
    return response;
  }
}

class ClashApiException implements Exception {
  ClashApiException(this.request, this.statusCode, this.message);

  final String request;
  final int statusCode;
  final String message;

  @override
  String toString() => 'clash_api $request 返回 $statusCode: $message';
}
