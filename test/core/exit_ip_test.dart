import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/exit_ip.dart';

void main() {
  test('从响应里取出 IP 和国家代码, 缺一个就算失败', () {
    expect(parseTrace('fl=1\nip=203.0.113.5\nts=1.2\nloc=JP\ntls=TLSv1.3\n'), (
      ip: '203.0.113.5',
      country: 'JP',
    ));
    expect(parseTrace('ip=203.0.113.5\n'), isNull);
    expect(parseTrace('<html>error</html>'), isNull);
  });

  test('用节点 id 和密钥登录代理, 节点不通时返回 null', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final request = StringBuffer();
    server.listen((socket) {
      socket.listen((data) {
        request.write(utf8.decode(data));
        socket.write('HTTP/1.1 502 Bad Gateway\r\ncontent-length: 0\r\n\r\n');
      });
    });
    final exit = await fetchExitIp(
      proxyPort: server.port,
      user: 'n1',
      password: 'a-b_c==',
    );
    expect(exit, isNull);
    expect('$request', startsWith('CONNECT 1.1.1.1:443 '));
    expect(
      '$request'.toLowerCase(),
      contains(
        'basic ${base64.encode(utf8.encode('n1:a-b_c=='))}'.toLowerCase(),
      ),
    );
  });

  test('代理隧道握手卡住时按连接超时快速返回 null 并断开套接字', () async {
    final disconnected = Completer<void>();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) {
      // 模拟失效节点：接受本机连接但迟迟无法连上远端，不回 200 Connection established。
      socket.listen(
        (_) {},
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
        },
      );
    });
    final watch = Stopwatch()..start();
    final exit = await fetchExitIp(
      proxyPort: server.port,
      user: 'dead-node',
      password: 'secret',
      connectTimeout: const Duration(milliseconds: 60),
      responseTimeout: const Duration(seconds: 5),
    );
    watch.stop();
    expect(exit, isNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    await disconnected.future.timeout(const Duration(seconds: 1));
  });
}
