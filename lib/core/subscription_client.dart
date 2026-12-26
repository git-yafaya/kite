// 下载订阅内容. 失败统一抛 SubscriptionException, 文字里不带订阅地址.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _timeout = Duration(seconds: 20);

Future<String> fetchSubscription(Uri url) async {
  final client = HttpClient();
  try {
    return await _download(client, url).timeout(_timeout);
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
  final response = await (await client.getUrl(url)).close();
  if (response.statusCode != HttpStatus.ok) {
    throw SubscriptionException('服务器返回 ${response.statusCode}');
  }
  // 正文只该有 ASCII, 乱码交给解析一步报错.
  return utf8
      .decodeStream(response.cast<List<int>>())
      .onError<FormatException>(
        (_, _) => throw const SubscriptionException('服务器响应有误'),
      );
}

class SubscriptionException implements Exception {
  const SubscriptionException(this.message);

  final String message;

  @override
  String toString() => '下载订阅失败: $message';
}
