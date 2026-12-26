import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late MockStreamHandlerEventSink statusSink;

  // 测试绑定默认拦截网络请求, 这里要连本机的假 clash_api.
  HttpOverrides.global = null;

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          statusSink = sink;
          sink.success('stopped');
        },
      ),
    );
  });

  test('节点, 选择和模式在重新加载后保留', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com#one\nhy2://b@y.com#two');
    await state.select(state.nodes.last.id);
    await state.setMode(RouteMode.global);

    final reloaded = await AppState.load();
    expect(reloaded.nodes.map((node) => node.name), ['one', 'two']);
    expect(reloaded.selected, state.nodes.last.id);
    expect(reloaded.mode, RouteMode.global);
  });

  test('删除选中的节点后回到自动', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com');
    await state.select(state.nodes.single.id);
    await state.removeNode(state.nodes.single.id);
    expect(state.nodes, isEmpty);
    expect(state.selected, autoTag);
  });

  test('保存同 id 的节点是覆盖而不是追加', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com#old');
    final node = state.nodes.single;
    await state.saveNode(
      Node(id: node.id, name: 'new', outbound: node.outbound),
    );
    expect(state.nodes.single.name, 'new');
  });

  test('连接时把完整配置交给内核', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com');
    await state.connect();
    expect(calls.single.method, 'start');
    final config = jsonDecode(calls.single.arguments as String) as Map;
    expect(config['inbounds'].single['type'], 'tun');
  });

  for (final stopEarly in [false, true]) {
    test('启动后${stopEarly ? '马上停止, 不' : ''}订阅流量', () async {
      final server = await HttpServer.bind('127.0.0.1', 9797);
      final gate = Completer<void>();
      final reached = Completer<void>();
      final paths = <String>[];
      server.listen((request) async {
        paths.add(request.uri.path);
        if (request.uri.path == '/proxies/auto') {
          reached.complete();
          await gate.future;
          request.response.write('{"now":"x"}');
        }
        if (request.uri.path == '/traffic') {
          for (var i = 0; i <= trafficHistoryLength; i++) {
            request.response.writeln('{"up":$i,"down":0}');
          }
        }
        await request.response.close();
      });

      final state = await AppState.load();
      await pumpEventQueue();
      statusSink.success('started');
      await reached.future;
      if (stopEarly) statusSink.success('stopping');
      await pumpEventQueue();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(paths.contains('/traffic'), !stopEarly);
      // 多推一条, 最早的那条应被挤掉.
      expect(
        [for (final item in state.trafficHistory) item.up],
        stopEarly
            ? isEmpty
            : [for (var i = 1; i <= trafficHistoryLength; i++) i],
      );
      state.dispose();
      await server.close(force: true);
    }, timeout: const Timeout(Duration(seconds: 5)));
  }
}
