// 下载订阅内容. 失败统一抛 SubscriptionException, 文字里不带订阅地址.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _connectTimeout = Duration(seconds: 10);
const _idleTimeout = Duration(seconds: 5);
const _timeout = Duration(seconds: 20);
final _gzipEnd = Uint8List.fromList(gzip.encode(const [0]));

Future<String> fetchSubscription(
  Uri url, {
  Duration connectTimeout = _connectTimeout,
  Duration timeout = _timeout,
}) async {
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = connectTimeout
    ..idleTimeout = _idleTimeout;
  try {
    return await _download(client, url).timeout(timeout);
  } on TimeoutException {
    throw const SubscriptionException('连接超时');
  } on SocketException {
    throw const SubscriptionException('无法连接服务器');
  } on TlsException {
    throw const SubscriptionException('服务器证书有误');
  } on HttpException {
    throw const SubscriptionException('服务器响应有误');
  } finally {
    client.close(force: true);
  }
}

Future<String> _download(HttpClient client, Uri url) async {
  final HttpClientResponse response;
  try {
    response = await (await client.getUrl(url)).close();
  } on ArgumentError {
    // HttpClient 自动跟随跳转，目标端口也可能越界。不要回显带凭据的地址。
    throw const SubscriptionException('订阅地址或跳转地址的端口有误');
  } on FormatException {
    throw const SubscriptionException('服务器返回的跳转地址有误');
  }
  if (response.statusCode != HttpStatus.ok) {
    throw SubscriptionException('服务器返回 ${response.statusCode}');
  }
  try {
    if (response.compressionState !=
        HttpClientResponseCompressionState.compressed) {
      return await utf8.decodeStream(response);
    }
    final text = await utf8.decodeStream(
      gzip.decoder.bind(_withGzipEnd(response)),
    );
    if (!text.endsWith('\x00')) throw const SubscriptionException('订阅内容不完整');
    return text.substring(0, text.length - 1);
  } on FormatException {
    throw const SubscriptionException('服务器响应有误');
  }
}

// Dart 解压截断的 gzip 也可能返回半条可解析的链接。追加一个独立的 gzip 成员，
// 确认解码器读到了末尾。零字节不属于 base64 正文，也不会和换行混淆。
Stream<List<int>> _withGzipEnd(Stream<List<int>> response) async* {
  yield* response;
  yield _gzipEnd;
}

class SubscriptionException implements Exception {
  const SubscriptionException(this.message);

  final String message;

  @override
  String toString() => '下载订阅失败: $message';
}
