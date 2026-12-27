import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const bad = {
    'type': 'hysteria2',
    'server': 'bad.example',
    'server_port': '443',
  };
  Future<AppState> open(WidgetTester tester, {bool legacy = false}) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      c,
    ) async {
      if (c.method == 'checkConfig') {
        final out = jsonDecode(c.arguments as String)['outbounds'][2];
        if (out['tls'] == null) {
          throw PlatformException(
            code: 'INVALID_CONFIG',
            message: 'initialize outbound[2]: TLS required',
          );
        }
      }
      return c.method == 'versions' ? {'app': '1', 'core': '2'} : null;
    });
    SharedPreferences.setMockInitialValues({
      if (legacy)
        'nodes': jsonEncode([
          {'id': 'old', 'name': '旧节点', 'outbound': bad},
        ]),
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    await tester.pumpAndSettle();
    if (legacy) {
      await tester.tap(find.byIcon(Icons.dns_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑 旧节点'));
      await tester.pumpAndSettle();
    }
    return state;
  }

  testWidgets('内核不接受时保留原始输入和错误，改好后再关闭弹窗', (tester) async {
    final state = await open(tester);
    await tester.tap(find.text('添加订阅或节点'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    final raw = {...bad, 'server_port': 443, 'tag': '示例'};
    await tester.enterText(input, jsonEncode(raw));
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('节点「示例」：请启用 TLS'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, jsonEncode(raw));
    expect(state.nodes, isEmpty);
    await tester.enterText(
      input,
      jsonEncode({
        ...raw,
        'tls': {'enabled': true},
      }),
    );
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('导入'), findsNothing);
    expect(state.nodes.single.name, '示例');
  });

  testWidgets('旧坏节点能打开 JSON，修好后保留原 ID', (tester) async {
    final state = await open(tester, legacy: true);
    final input = find.widgetWithText(TextField, 'JSON');
    expect(input, findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('server_port 的类型有误'), findsOneWidget);
    expect(state.nodes.single.outbound['server_port'], '443');
    await tester.enterText(
      input,
      jsonEncode({
        ...bad,
        'server_port': 443,
        'tls': {'enabled': true},
      }),
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('编辑节点'), findsNothing);
    expect(state.nodes.single.id, 'old');
    expect(state.nodes.single.outbound['server_port'], 443);
  });

  testWidgets('旧坏节点无需先修好就能删除', (tester) async {
    final state = await open(tester, legacy: true);
    await tester.tap(find.text('删除节点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(state.nodes, isEmpty);
    expect(find.text('添加订阅或节点'), findsOneWidget);
  });
}
