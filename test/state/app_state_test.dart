import 'dart:convert';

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
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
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
}
