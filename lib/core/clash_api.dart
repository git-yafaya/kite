// sing-box clash_api 的 HTTP 客户端: 切模式, 切节点, 测延迟, 实时流量.
import 'dart:convert';
import 'dart:io';

typedef Traffic = ({int up, int down});

class ClashApi {
  ClashApi({required this.address, required this.secret});

  /// 形如 127.0.0.1:9797.
  final String address;
  final String secret;

  static const _delayTimeout = Duration(seconds: 5);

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
  Stream<Traffic> traffic() async* {
    final response = await _send('GET', '/traffic');
    final lines = response
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      final json = jsonDecode(line) as Map<String, dynamic>;
      yield (up: json['up'] as int, down: json['down'] as int);
    }
  }

  void close() => _client.close(force: true);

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
