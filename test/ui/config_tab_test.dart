import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/config_tab.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('订阅节点单独分组, 不能编辑, 可以连同订阅一起删除', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => null,
    );
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({
      'subscriptions': jsonEncode([
        {'id': 's', 'url': 'https://sub.example.com/secret'},
      ]),
      'nodes': jsonEncode([
        {
          'id': '1',
          'name': '手动',
          'outbound': {
            'type': 'hysteria2',
            'server': 'node.example',
            'server_port': 443,
            'tls': {'enabled': true},
          },
        },
        {
          'id': '2',
          'name': '东京',
          'outbound': {'type': 'vless'},
          'subscription': 's',
        },
      ]),
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (_, _) =>
                ConfigTab(state: state, onAdd: () {}, onEdit: (_) {}),
          ),
        ),
      ),
    );

    expect(find.text('sub.example.com'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('VLESS'), findsOneWidget);
    expect(find.byTooltip('编辑 手动'), findsOneWidget);
    expect(find.byTooltip('编辑 东京'), findsNothing);

    await tester.tap(find.byTooltip('删除订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('东京'), findsNothing);
    expect(find.text('手动'), findsOneWidget);
  });
}
