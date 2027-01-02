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

  test('批量测速合并帧内通知，启动立即同步通知且返回前冲刷最终状态', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('{"delay":18}');
      await request.response.close();
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);
    final nodes = [for (var i = 0; i < 50; i++) _node('node-$i')];

    var notifications = 0;
    bool? firstTestingSnapshot;
    bool? lastTestingSnapshot;
    var lastCountSnapshot = 0;
    late final NodeTests tests;
    tests = NodeTests(
      api,
      VpnChannel(),
      () {
        notifications++;
        firstTestingSnapshot ??= tests.testing;
        lastTestingSnapshot = tests.testing;
        lastCountSnapshot = tests.delays.length;
      },
      () async => (nodes: nodes, connected: true),
      maxConcurrency: 10,
      notifyInterval: const Duration(milliseconds: 50),
    );
    addTearDown(tests.dispose);

    final future = tests.testDelays();
    // 启动测速必须在当前同步栈立刻通知 testing = true。
    expect(notifications, 1);
    expect(firstTestingSnapshot, isTrue);

    await future;
    // await 返回时所有监听者必须已收到完整最终状态，且 50 个节点的通知被大幅合并。
    expect(tests.testing, isFalse);
    expect(tests.delays, hasLength(50));
    expect(lastTestingSnapshot, isFalse);
    expect(lastCountSnapshot, 50);
    expect(notifications, lessThan(10));

    // 等待超过一个合并窗口，确认定时器已在 finally 中清理，不会残留迟到通知。
    final settledNotifications = notifications;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(notifications, settledNotifications);
  });

  test('invalidate 立即取消待发的合并通知，避免失效后多余回调', () async {
    final secondWaveGate = Completer<void>();
    final firstDone = Completer<void>();
    var count = 0;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (++count == 1) {
        request.response.write('{"delay":12}');
        await request.response.close();
        if (!firstDone.isCompleted) firstDone.complete();
      } else {
        await secondWaveGate.future;
        request.response.write('{"delay":20}');
        await request.response.close();
      }
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);
    final nodes = [_node('n-0'), _node('n-1')];
    var notifications = 0;
    final tests = NodeTests(
      api,
      VpnChannel(),
      () => notifications++,
      () async => (nodes: nodes, connected: true),
      maxConcurrency: 2,
      notifyInterval: const Duration(milliseconds: 60),
    );
    addTearDown(tests.dispose);

    final running = tests.testDelays();
    await firstDone.future.timeout(const Duration(seconds: 2));
    await pumpEventQueue();
    // n-0 已写入结果但处于合并窗口内，尚未单独触发 _changed。
    expect(notifications, 1);

    tests.invalidate(nodesChanged: true);
    secondWaveGate.complete();
    await running;
    final afterFinish = notifications;

    // 超过原 60ms 窗口后也不应再有残留定时器触发。
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(notifications, afterFinish);
    expect(tests.delays, isEmpty);
  });

  test('共用临时内核启动失败时不漏锁不死锁，双方正常复位且后续重试可恢复', () async {
    final startGate = Completer<void>();
    var failStart = true;
    final vpnCalls = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      vpnCalls.add(call.method);
      if (call.method == 'startTest') {
        await startGate.future;
        if (failStart) {
          throw PlatformException(code: 'START_FAILED', message: 'bind error');
        }
      }
      return null;
    });

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('{"delay":15}');
      await request.response.close();
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);
    final tests = NodeTests(
      api,
      VpnChannel(),
      () {},
      () async => (nodes: [_node('n-0')], connected: false),
    );
    addTearDown(tests.dispose);

    final d1 = expectLater(
      tests.testDelays(),
      throwsA(isA<PlatformException>()),
    );
    final e1 = expectLater(
      tests.testExits(),
      throwsA(isA<PlatformException>()),
    );
    await pumpEventQueue();
    expect(tests.testing && tests.testingExits, isTrue);

    startGate.complete();
    await Future.wait([d1, e1]).timeout(const Duration(seconds: 2));
    // 未启动成功的临时内核不调 stopTest，且双方状态完全复位。
    expect(vpnCalls, ['startTest']);
    expect(tests.testing || tests.testingExits, isFalse);

    // 后续重试不应被失败的旧 _Session 卡住。
    failStart = false;
    await tests.testDelays().timeout(const Duration(seconds: 2));
    expect(tests.delays, {'n-0': 15});
    expect(vpnCalls, ['startTest', 'startTest', 'stopTest']);
  });

  test('stopTest 进行中同版本或新版本并发重入均严格等待旧内核关停且隔离关停异常', () async {
    final stopGate = Completer<void>();
    final stopEntered = Completer<void>();
    var stopCount = 0;
    var failFirstStop = false;
    final vpnCalls = <String>[];

    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      vpnCalls.add(call.method);
      if (call.method == 'stopTest' && ++stopCount == 1) {
        if (!stopEntered.isCompleted) stopEntered.complete();
        await stopGate.future;
        if (failFirstStop) {
          throw PlatformException(code: 'STOP_ERR', message: 'stop failed');
        }
      }
      return null;
    });

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('{"delay":21}');
      await request.response.close();
    });

    final api = ClashApi(address: '127.0.0.1:${server.port}', secret: 's');
    addTearDown(api.close);
    final tests = NodeTests(
      api,
      VpnChannel(),
      () {},
      () async => (nodes: [_node('n-0')], connected: false),
    );
    addTearDown(tests.dispose);

    // 第一次测延迟进入 stopTest 挂起期间，立即触发同 revision 的出口测试与新 revision 的重测。
    failFirstStop = true;
    final first = tests.testDelays();
    await stopEntered.future.timeout(const Duration(seconds: 2));

    tests.invalidate();
    final nextRevision = tests.testDelays();
    await pumpEventQueue();
    // stopTest 完成前绝不能提前发出第二次 startTest。
    expect(vpnCalls, ['startTest', 'stopTest']);

    stopGate.complete();
    await first; // 旧版本已被 invalidate，旧 stopTest 的 PlatformException 被安全消化。
    await nextRevision.timeout(const Duration(seconds: 2));
    expect(vpnCalls, ['startTest', 'stopTest', 'startTest', 'stopTest']);
    expect(tests.delays, {'n-0': 21});
  });
}
