import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const noTls = {
    'type': 'hysteria2',
    'server': 'bad.example',
    'server_port': 443,
  };
  const vless = {
    'type': 'vless',
    'server': 'a.example',
    'server_port': 443,
    'uuid': '11111111-1111-4111-a111-111111111111',
    'tls': {'enabled': true},
  };
  Future<AppState> open(WidgetTester tester, {bool saved = false}) async {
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
      if (saved)
        'nodes': jsonEncode([
          {'id': 'v', 'name': '示例', 'outbound': vless},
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
    if (saved) {
      await tester.tap(find.byIcon(Icons.dns_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑 示例'));
      await tester.pumpAndSettle();
    }
    return state;
  }

  testWidgets('内核不接受时保留原始输入和错误，改好后再关闭弹窗', (tester) async {
    final state = await open(tester);
    await tester.tap(find.text('添加订阅或节点'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    final raw = {...noTls, 'tag': '示例'};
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

  testWidgets('其他协议直接改 JSON: 写错时说明原因, 改好后保留原 ID, 也能删除', (tester) async {
    final state = await open(tester, saved: true);
    final input = find.widgetWithText(TextField, 'JSON');
    await tester.enterText(input, jsonEncode({...vless, 'server_port': '443'}));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('server_port 的类型有误'), findsOneWidget);
    expect(state.nodes.single.outbound['server_port'], 443);
    await tester.enterText(input, jsonEncode({...vless, 'server_port': 8443}));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('编辑节点'), findsNothing);
    expect(state.nodes.single.id, 'v');
    expect(state.nodes.single.outbound['server_port'], 8443);

    await tester.tap(find.byTooltip('编辑 示例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除节点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(state.nodes, isEmpty);
  });
}
