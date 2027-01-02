import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/hysteria2.dart';
import 'package:kite/config/node.dart';
import 'package:kite/core/clash_api.dart';
import 'package:kite/core/vpn_channel.dart';
import 'package:kite/state/node_tests.dart';

Node _node(String id) => Node(
  id: id,
  name: id,
  outbound: const Hysteria2Fields(server: 'node.example').applyTo({}),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => null,
    );
  });

  test('并发探测数严格受限于上限，且慢节点不会阻塞后续健康节点完成', () async {
    final slowGate = Completer<void>();
    final fourSlowBlocked = Completer<void>();
    var active = 0;
    var maxActive = 0;
    var slowInFlight = 0;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      active++;
      if (active > maxActive) maxActive = active;
      try {
        final path = request.uri.path;
        if (path.contains('/slow-')) {
          if (++slowInFlight == 4 && !fourSlowBlocked.isCompleted) {
            fourSlowBlocked.complete();
          }
          await slowGate.future;
          request.response.statusCode = HttpStatus.gatewayTimeout;
        } else {
          // 让出事件循环，确保若有越界并发能被观测到。
          await Future<void>.delayed(const Duration(milliseconds: 5));
          request.response.write('{"delay":25}');
        }
        await request.response.close();
      } finally {
        active--;
      }
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);

    // 4 个慢节点排在最前，后面跟 20 个健康节点；并发上限设为 8。
    final nodes = [
      for (var i = 0; i < 4; i++) _node('slow-$i'),
      for (var i = 0; i < 20; i++) _node('fast-$i'),
    ];
    final allFastDone = Completer<void>();
    late final NodeTests tests;
    tests = NodeTests(
      api,
      VpnChannel(),
      () {
        final fastCount = tests.delays.keys
            .where((id) => id.startsWith('fast-'))
            .length;
        if (fastCount == 20 && !allFastDone.isCompleted) {
          allFastDone.complete();
        }
      },
      () async => (nodes: nodes, connected: true),
      maxConcurrency: 8,
    );

    final running = tests.testDelays();
    await fourSlowBlocked.future.timeout(const Duration(seconds: 2));
    // 即使前 4 个慢节点仍未超时返回，剩余 4 个工作槽位也应滑窗跑完后面全部 20 个快节点！
    await allFastDone.future.timeout(const Duration(seconds: 2));
    expect(maxActive, lessThanOrEqualTo(8));
    expect(maxActive, greaterThan(4));

    slowGate.complete();
    await running;
    expect(tests.delays, hasLength(24));
    for (var i = 0; i < 4; i++) {
      expect(tests.delays['slow-$i'], isNull);
    }
    for (var i = 0; i < 20; i++) {
      expect(tests.delays['fast-$i'], 25);
    }
  });

  test('中途 invalidate 立即停止派发排队中的剩余节点', () async {
    final firstBatchGate = Completer<void>();
    final batchFull = Completer<void>();
    final requested = <String>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requested.add(request.uri.path);
      if (requested.length == 4 && !batchFull.isCompleted) {
        batchFull.complete();
      }
      await firstBatchGate.future;
      request.response.write('{"delay":30}');
      await request.response.close();
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);
    final nodes = [for (var i = 0; i < 20; i++) _node('n-$i')];
    final tests = NodeTests(
      api,
      VpnChannel(),
      () {},
      () async => (nodes: nodes, connected: true),
      maxConcurrency: 4,
    );

    final future = tests.testDelays();
    await batchFull.future.timeout(const Duration(seconds: 2));
    tests.invalidate(nodesChanged: true);
    firstBatchGate.complete();
    await future;

    // 取消后未进入并发窗口的 16 个节点绝不额外发起网络请求。
    expect(requested, hasLength(4));
    expect(tests.delays, isEmpty);
    expect(tests.testing, isFalse);
  });
}
