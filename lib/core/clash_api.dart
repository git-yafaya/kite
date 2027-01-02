// sing-box clash_api 的 HTTP 客户端: 切模式, 切节点, 测延迟, 日志.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 按严重程度从低到高.
enum LogLevel { info, warn, error }

typedef LogEntry = ({LogLevel level, String message});

class ClashApi {
  ClashApi({
    required this.address,
    required this.secret,
    Duration delayTimeout = _defaultDelayTimeout,
    Duration delayGrace = _defaultDelayGrace,
  }) : _delayTimeout = delayTimeout,
       _delayGuardTimeout = delayTimeout + delayGrace;

  /// 形如 127.0.0.1:9797.
  final String address;
  final String secret;
  final Duration _delayTimeout;
  final Duration _delayGuardTimeout;

  static const _connectTimeout = Duration(seconds: 2);
  static const _idleTimeout = Duration(seconds: 15);
  static const _defaultDelayTimeout = Duration(seconds: 5);
  static const _defaultDelayGrace = Duration(seconds: 1);

  /// 远高于并发测速上限，给日志长连接、切节点和切模式留足免排队通道。
  static const maxConnectionsPerHost = 64;

  HttpClient? _client;

  HttpClient _ensureClient() => _client ??= HttpClient()
    ..maxConnectionsPerHost = maxConnectionsPerHost
    ..connectionTimeout = _connectTimeout
    ..idleTimeout = _idleTimeout;

  Future<void> setMode(String mode) =>
      _request('PATCH', '/configs', body: {'mode': mode});

  Future<void> select(String group, String tag) => _request(
    'PUT',
    '/proxies/${Uri.encodeComponent(group)}',
    body: {'name': tag},
  );

  /// 延迟毫秒数, 超时或连不上返回 null.
  Future<int?> delay(String tag) async {
    try {
      final json = await _requestJson(
        '/proxies/${Uri.encodeComponent(tag)}/delay'
        '?timeout=${_delayTimeout.inMilliseconds}',
        timeout: _delayGuardTimeout,
      );
      return json['delay'] as int;
    } on TimeoutException {
      return null;
    } on ClashApiException catch (error) {
      if (error.statusCode == HttpStatus.gatewayTimeout ||
          error.statusCode == HttpStatus.serviceUnavailable) {
        return null;
      }
      rethrow;
    }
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

  void close() => _client?.close(force: true);

  /// 等首条日志时内核可能还没发响应头。取消要能中止请求，也要能取消已开始的响应流。
  Stream<Map<String, dynamic>> _jsonLines(String path) async* {
    final request = await _open('GET', path);
    try {
      // yield* 会把取消传给响应流。await for 要等下一条日志才能退出。
      final response = _send(request, path);
      yield* response
          .asStream()
          .asyncExpand((body) => body)
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .transform(_logDecoder);
    } finally {
      request.abort();
    }
  }

  static final _logDecoder =
      StreamTransformer<String, Map<String, dynamic>>.fromHandlers(
        handleData: (line, sink) =>
            sink.add(jsonDecode(line) as Map<String, dynamic>),
        handleError: (error, stack, sink) {
          // 内核断开时立即结束，避免 LineSplitter 随后把半行当成完整 JSON。
          if (error is HttpException) {
            sink.close();
          } else {
            sink.addError(error, stack);
          }
        },
      );

  Future<Map<String, dynamic>> _requestJson(
    String path, {
    Duration? timeout,
  }) async =>
      jsonDecode(await _request('GET', path, timeout: timeout))
          as Map<String, dynamic>;

  Future<String> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final opening = _open(method, path);
    final request = await (timeout == null
        ? opening
        : opening.timeout(timeout));
    HttpClientResponse? response;
    final guard = timeout == null
        ? null
        : Timer(timeout, () {
            request.abort(TimeoutException(null, timeout));
            response?.detachSocket().then(
              (socket) => socket.destroy(),
              onError: (_) {},
            );
          });
    try {
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final sent = _send(request, path);
      response = await (timeout == null ? sent : sent.timeout(timeout));
      final decoded = utf8.decodeStream(response);
      return await (timeout == null ? decoded : decoded.timeout(timeout));
    } finally {
      guard?.cancel();
    }
  }

  Future<HttpClientRequest> _open(String method, String path) async {
    final request = await _ensureClient().openUrl(
      method,
      Uri.parse('http://$address$path'),
    );
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
    return request;
  }

  Future<HttpClientResponse> _send(
    HttpClientRequest request,
    String path,
  ) async {
    final response = await request.close();
    if (response.statusCode >= HttpStatus.badRequest) {
      final message = await utf8.decodeStream(response);
      throw ClashApiException(
        '${request.method} $path',
        response.statusCode,
        message,
      );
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
