import 'dart:async';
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
        case '/logs':
          response.write(
            '{"type":"info","payload":"a"}\n'
            '{"type":"warn","payload":"b"}\n'
            '{"type":"fatal","payload":"c"}\n',
          );
        case '/proxies/proxy':
          response.statusCode = HttpStatus.noContent;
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

  test('测延迟: 超时返回 null, 其他错误抛出', () async {
    expect(await api.delay('ok'), 42);
    expect(await api.delay('dead'), isNull);
    expect(() => api.delay('missing'), throwsA(isA<ClashApiException>()));
  });

  test('逐行解析日志', () async {
    expect(await api.logs().toList(), [
      (level: LogLevel.info, message: 'a'),
      (level: LogLevel.warn, message: 'b'),
      (level: LogLevel.error, message: 'c'),
    ]);
  });

  for (final sent in [false, true]) {
    test('收到第一条日志${sent ? "后" : "前"}退出，立即断开本次请求', () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);
      final client = ClashApi(
        address: '127.0.0.1:${listener.port}',
        secret: 's',
      );
      addTearDown(client.close);
      final received = Completer<LogEntry>();
      final logs = client.logs().listen(received.complete);
      final socket = await listener.first;
      addTearDown(socket.destroy);
      final lines = StreamIterator(
        utf8.decoder.bind(socket).transform(const LineSplitter()),
      );
      do {
        expect(await lines.moveNext(), isTrue);
      } while (lines.current.isNotEmpty);
      if (sent) {
        const line = '{"type":"info","payload":"one"}\n';
        socket.write(
          'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
          '${line.length.toRadixString(16)}\r\n$line\r\n',
        );
        await socket.flush();
        expect((await received.future).message, 'one');
        await pumpEventQueue(); // 等客户端读完这一条，进入等待下一条的状态。
      }
      // 内核不再发送数据，也不主动结束响应。
      const limit = Duration(seconds: 2);
      await logs.cancel().timeout(limit);
      expect(await lines.moveNext().timeout(limit), isFalse);
    });
  }

  test('内核途中断开时只保留完整日志，半行不会被当成一条 JSON', () async {
    final cut = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(cut.close);
    const line = '{"type":"info","payload":"one"}\n{"type":"info","pay';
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
    expect(await api.logs().toList(), [(level: LogLevel.info, message: 'one')]);
  });
}
