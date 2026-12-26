import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/clash_api.dart';

void main() {
  late HttpServer server;
  late ClashApi api;
  final requests = <String>[];

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      final auth = request.headers.value('authorization');
      requests.add('${request.method} ${request.uri.path} $auth $body');
      final response = request.response;
      switch (request.uri.path) {
        case '/traffic':
          response.write('{"up":1,"down":2}\n{"up":3,"down":4}\n');
        case '/logs':
          response.write(
            '{"type":"info","payload":"a"}\n'
            '{"type":"warn","payload":"b"}\n'
            '{"type":"fatal","payload":"c"}\n',
          );
        case '/proxies/proxy':
          response.write('{"now":"auto"}');
        case '/proxies/ok/delay':
          response.write('{"delay":42}');
        case '/proxies/dead/delay':
          response.statusCode = 504;
        default:
          response.statusCode = 404;
      }
      await response.close();
    });
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('切换节点时带上密钥和请求体', () async {
    await api.select('proxy', 'n1');
    expect(requests, ['PUT /proxies/proxy Bearer s {"name":"n1"}']);
  });

  test('读取当前选择', () async {
    expect(await api.selected('proxy'), 'auto');
  });

  test('测延迟: 超时返回 null, 其他错误抛出', () async {
    expect(await api.delay('ok'), 42);
    expect(await api.delay('dead'), isNull);
    expect(() => api.delay('missing'), throwsA(isA<ClashApiException>()));
  });

  test('逐行解析流量', () async {
    expect(await api.traffic().toList(), [(up: 1, down: 2), (up: 3, down: 4)]);
  });

  test('逐行解析日志', () async {
    expect(await api.logs().toList(), [
      (level: LogLevel.info, message: 'a'),
      (level: LogLevel.warn, message: 'b'),
      (level: LogLevel.error, message: 'c'),
    ]);
  });

  test('内核掐断持续推送的连接时正常结束, 不抛错', () async {
    final cut = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(cut.close);
    const line = '{"up":1,"down":2}\n';
    cut.listen((socket) async {
      await socket.first;
      socket.write(
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
        '${line.length.toRadixString(16)}\r\n$line\r\n',
      );
      await socket.flush();
      await socket.close();
    });
    final api = ClashApi(address: '127.0.0.1:${cut.port}', secret: 's');
    addTearDown(api.close);
    expect(await api.traffic().toList(), [(up: 1, down: 2)]);
  });
}
