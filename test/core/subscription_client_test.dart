import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/subscription_client.dart';

void main() {
  test('旧地址混入分享链接或节点 JSON 时不发请求，正常编码地址不受影响', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var calls = 0;
    server.listen((request) async {
      calls++;
      request.response.write('ok');
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}/sub';
    for (final separator in ['\n', '\r\n', ' ', '\t', '\u3000', '\u2003']) {
      for (final second in [
        'https://extra.example/list',
        'hy2://demo@node.example',
        'vless://demo@node.example',
        '{"type":"hysteria2","password":"demo"}',
        '[ {"type":"hysteria2","password":"demo"} ]',
      ]) {
        final stored = Uri.parse('$base?group=main$separator$second')
            .toString();
        await expectLater(
          fetchSubscription(Uri.parse(stored)),
          throwsA(
            isA<SubscriptionException>().having(
              (e) => e.message,
              '提示',
              allOf(contains('订阅地址'), isNot(contains('demo'))),
            ),
          ),
        );
      }
    }
    expect(calls, 0);
    for (final path in [
      '/two%20words',
      '?next=https://another.example',
      '?param=see%20https%3A%2F%2Fexample.org',
      '/two%20%5Bnodes%5D',
    ]) {
      expect(await fetchSubscription(Uri.parse('$base$path')), 'ok');
    }
    expect(calls, 4);
  });

  test('订阅支持未压缩、分块和多段 gzip，截断或损坏时拒绝部分正文', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const links = 'hy2://demo@a.example#first\nhy2://demo@b.example#second';
    final body = '${base64.encode(utf8.encode(links))}\r\n';
    final bytes = ascii.encode(body);
    final full = gzip.encode(bytes);
    final split = [
      ...gzip.encode(bytes.sublist(0, 30)),
      ...gzip.encode(bytes.sublist(30)),
    ];
    final cases = {
      'plain': bytes,
      'gzip': full,
      'chunked': full,
      'split': split,
      'half': full.sublist(0, full.length ~/ 2),
      'trailer': full.sublist(0, full.length - 1),
      'partial-split': split.sublist(0, split.length - 3),
      'wrong': [...full.take(full.length - 1), full.last ^ 1],
    };
    server.listen((request) async {
      final name = request.uri.path.substring(1);
      final data = cases[name]!;
      final response = request.response;
      if (name != 'plain') {
        response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      }
      if (name == 'chunked') {
        response.add(data.sublist(0, 12));
        await response.flush();
        response.add(data.sublist(12));
      } else {
        response.contentLength = data.length;
        response.add(data);
      }
      await response.close();
    });

    Future<String> fetch(String name) =>
        fetchSubscription(Uri.parse('http://127.0.0.1:${server.port}/$name'));
    for (final name in ['plain', 'gzip', 'chunked', 'split']) {
      expect(await fetch(name), body, reason: name);
    }
    for (final name in ['half', 'trailer', 'partial-split', 'wrong']) {
      await expectLater(
        fetch(name),
        throwsA(isA<SubscriptionException>()),
        reason: name,
      );
    }
  });

  test('跟随正常跳转，错误跳转地址不会泄漏订阅凭据或抛出底层异常', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/list') {
        request.response.write('body');
      } else {
        final port = path.substring(1);
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:$port/list?token=private-fixture',
          );
      }
      await request.response.close();
    });
    final address = Uri.parse('http://127.0.0.1:${server.port}/');
    expect(await fetchSubscription(address.resolve('${server.port}')), 'body');
    for (final invalid in ['65536', 'oops']) {
      await expectLater(
        fetchSubscription(address.resolve(invalid)),
        throwsA(
          isA<SubscriptionException>().having(
            (e) => e.message,
            '跳转地址',
            isNot(contains('private-fixture')),
          ),
        ),
      );
    }
  });
}
