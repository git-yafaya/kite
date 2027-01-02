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

  test('本机控制请求复用长连接，并对特殊标签正确编码', () async {
    final ports = <int>{};
    final paths = <String>[];
    final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => local.close(force: true));
    local.listen((request) async {
      ports.add(request.connectionInfo!.remotePort);
      paths.add('${request.method} ${request.uri.path}');
      await request.drain<void>();
      if (request.uri.path.endsWith('/delay')) {
        request.response.write('{"delay":18}');
      } else {
        request.response.statusCode = HttpStatus.noContent;
      }
      await request.response.close();
    });
    final client = ClashApi(address: '127.0.0.1:${local.port}', secret: 's');
    addTearDown(client.close);

    await client.setMode('Rule');
    await client.select('proxy', 'a/b#1');
    expect(await client.delay('a/b#1'), 18);
    expect(ports, hasLength(1));
    expect(paths, [
      'PATCH /configs',
      'PUT /proxies/proxy',
      'GET /proxies/a%2Fb%231/delay',
    ]);
  });

  test('大批量测延迟与日志流并存时，后续节点与切模式零排队阻塞', () async {
    final slowGate = Completer<void>();
    var slowArrived = 0;
    final allSlowInFlight = Completer<void>();
    final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => local.close(force: true));
    local.listen((request) async {
      await request.drain<void>();
      final path = request.uri.path;
      if (path == '/logs') {
        request.response.bufferOutput = false;
        request.response.write('{"type":"info","payload":"live"}\n');
        await request.response.flush();
        await slowGate.future;
      } else if (path.contains('/slow-')) {
        if (++slowArrived == 10 && !allSlowInFlight.isCompleted) {
          allSlowInFlight.complete();
        }
        await slowGate.future;
        request.response.statusCode = HttpStatus.gatewayTimeout;
      } else if (path.endsWith('/delay')) {
        request.response.write('{"delay":12}');
      } else {
        request.response.statusCode = HttpStatus.noContent;
      }
      await request.response.close();
    });

    final client = ClashApi(address: '127.0.0.1:${local.port}', secret: 's');
    addTearDown(client.close);

    final logReady = Completer<void>();
    final sub = client.logs().listen((_) {
      if (!logReady.isCompleted) logReady.complete();
    });
    addTearDown(sub.cancel);
    await logReady.future;

    // 先挂起 10 个慢节点（远超默认单主机 6 连接限制）。
    final slows = [for (var i = 0; i < 10; i++) client.delay('slow-$i')];
    await allSlowInFlight.future;

    // 此时切节点、切模式和快节点探测都必须立即完成，不被慢请求阻塞。
    await client.select('proxy', 'fast-0').timeout(const Duration(seconds: 1));
    await client.setMode('Global').timeout(const Duration(seconds: 1));
    final fastResults = await Future.wait([
      for (var i = 0; i < 10; i++) client.delay('fast-$i'),
    ]).timeout(const Duration(seconds: 1));
    expect(fastResults, everyElement(12));

    slowGate.complete();
    expect(await Future.wait(slows), everyElement(isNull));
  });

  test('服务端测延迟挂死超过兜底限时时主动中止连接并返回 null', () async {
    final closedOnServer = Completer<void>();
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(listener.close);
    listener.listen((socket) {
      socket.listen(
        (_) {},
        onDone: () {
          if (!closedOnServer.isCompleted) closedOnServer.complete();
        },
      );
    });
    final client = ClashApi(
      address: '127.0.0.1:${listener.port}',
      secret: 's',
      delayTimeout: const Duration(milliseconds: 40),
      delayGrace: const Duration(milliseconds: 40),
    );
    addTearDown(client.close);

    expect(
      await client.delay('hung').timeout(const Duration(seconds: 1)),
      isNull,
    );
    await closedOnServer.future.timeout(const Duration(seconds: 1));
  });

  test('服务端已发 200 响应头但响应体挂死时，到期立即销毁连接并返回 null', () async {
    final closedOnServer = Completer<void>();
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(listener.close);
    listener.listen((socket) {
      var replied = false;
      socket.listen(
        (_) {
          if (!replied) {
            replied = true;
            socket.write(
              'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n',
            );
          }
        },
        onDone: () {
          if (!closedOnServer.isCompleted) closedOnServer.complete();
        },
      );
    });
    final client = ClashApi(
      address: '127.0.0.1:${listener.port}',
      secret: 's',
      delayTimeout: const Duration(milliseconds: 40),
      delayGrace: const Duration(milliseconds: 40),
    );
    addTearDown(client.close);

    expect(
      await client.delay('body-hung').timeout(const Duration(seconds: 1)),
      isNull,
    );
    await closedOnServer.future.timeout(const Duration(seconds: 1));
  });

  test('日志流在建连完成前立刻取消不会泄漏悬挂请求，空行自动忽略', () async {
    final accepted = Completer<Socket>();
    final closed = Completer<void>();
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(listener.close);
    listener.listen((socket) {
      if (!accepted.isCompleted) accepted.complete(socket);
      socket.listen(
        (_) {},
        onDone: () {
          if (!closed.isCompleted) closed.complete();
        },
      );
    });
    final client = ClashApi(
      address: '127.0.0.1:${listener.port}',
      secret: 's',
    );
    addTearDown(client.close);

    // 订阅后同一事件帧内立刻取消（此时 _open 尚未完成）。
    final sub = client.logs().listen((_) {});
    await sub.cancel();
    await pumpEventQueue();
    if (accepted.isCompleted) {
      await closed.future.timeout(const Duration(seconds: 1));
    }
  });
}
