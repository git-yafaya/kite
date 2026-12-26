import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/labels.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('添加, 选择, 编辑节点, 并提示连接失败', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async => call.method == 'start'
          ? throw PlatformException(code: 'denied', message: '未授权')
          : null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({});
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );

    await tester.tap(find.text('添加节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'trojan://x');
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('不支持 trojan:// 链接'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField),
      'hy2://a@x.com?obfs=gecko&obfs-password=o#hk',
    );
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('hk'));
    await tester.pumpAndSettle();
    expect(state.selected, state.nodes.single.id);

    await tester.tap(find.byTooltip('编辑 hk'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '名称'), 'tokyo');
    await tester.scrollUntilVisible(
      find.text('删除节点'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('最大包大小'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('tokyo'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.space_dashboard_rounded));
    await tester.pumpAndSettle();
    expect(find.text('tokyo'), findsOneWidget);
    await tester.tap(find.text('未连接'));
    await tester.pumpAndSettle();
    expect(find.text('连接失败：未授权'), findsOneWidget);
  });

  test('网速单位换算', () {
    expect(formatSpeed(1023), '1023 B/s');
    expect(formatSpeed(1536), '1.5 KB/s');
    expect(formatSpeed(5 * 1024 * 1024), '5.0 MB/s');
  });
}
