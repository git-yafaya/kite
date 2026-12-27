import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/labels.dart';
import 'package:kite/ui/row_card.dart';
import 'package:kite/ui/speed_card.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('服务推送只更新代理流量卡片，配置页节点行保持不变', (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
          sink.success('stopped');
        },
      ),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async =>
          call.method == 'versions' ? {'app': '1', 'core': '2'} : null,
    );
    SharedPreferences.setMockInitialValues({});
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@node.example#Tokyo');
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    sink.success('started');
    await tester.pumpAndSettle();
    void tick(int n) =>
        sink.success({'up': n, 'down': 0, 'totalUp': n, 'totalDown': 0});
    tick(1);
    await tester.pumpAndSettle();
    expect(tester.widget<SpeedCard>(find.byType(SpeedCard)).total.up, 1);
    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    final row = find.widgetWithText(RowItem, 'Tokyo');
    final before = tester.widget<RowItem>(row);
    for (var i = 2; i <= 4; i++) {
      tick(i);
      await tester.pump();
      expect(tester.widget<RowItem>(row), same(before));
    }
    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pumpAndSettle();
    expect(tester.widget<SpeedCard>(find.byType(SpeedCard)).total.up, 4);
  });

  testWidgets('添加, 选择, 编辑节点, 并提示连接失败', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async => switch (call.method) {
        'start' => throw PlatformException(code: 'denied', message: '未授权'),
        'startTest' => throw PlatformException(code: 'x', message: '端口被占用'),
        'versions' => {'app': '1', 'core': '2'},
        _ => null,
      },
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

    await tester.tap(find.text('添加订阅或节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'trojan://x');
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('不支持 trojan:// 链接'), findsOneWidget);

    // 真发出请求时, 测试环境的 HttpClient 一律返回 400, 提示会变成下载失败.
    const joined = 'https://sub.example/feed\nhy2://demo@node.example';
    await tester.enterText(find.byType(TextField), joined);
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    expect(find.text('订阅地址请单独粘贴，一次一个'), findsOneWidget);
    expect(find.text(joined), findsOneWidget);
    expect(state.subscriptions, isEmpty);

    await tester.enterText(
      find.byType(TextField),
      'hy2://a@x.com?obfs=gecko&obfs-password=o#hk',
    );
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('测延迟'));
    await tester.pumpAndSettle();
    expect(find.text('测试失败：端口被占用'), findsOneWidget);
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

    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pumpAndSettle();
    expect(find.text('tokyo'), findsOneWidget);
    await tester.tap(find.text('未连接'));
    await tester.pumpAndSettle();
    expect(find.text('连接失败：未授权'), findsOneWidget);
  });

  testWidgets('配置页空状态也能添加; 规则能加能改能删; 未连接时看流量去向有提示', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async =>
          call.method == 'versions' ? {'app': '1', 'core': '2'} : null,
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
        theme: darkTheme,
        home: HomePage(state: state),
      ),
    );

    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加订阅或节点'));
    await tester.pumpAndSettle();
    expect(find.text('手动填写'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('拦截广告'));
    await tester.pumpAndSettle();
    expect(state.blockAds, isTrue);
    await tester.tap(find.byTooltip('添加规则'));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写网址或 IP，如 example.com'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'https://example.com/a');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.siteRules.single.direct, isFalse);

    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('直连')),
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.siteRules.single.direct, isTrue);

    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsNothing);
    expect(state.siteRules, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('流量去向'));
    await tester.pumpAndSettle();
    expect(find.text('连接后可查看流量去向'), findsOneWidget);
  });

  test('网速单位换算', () {
    expect(formatSpeed(1023), '1023 B/s');
    expect(formatSpeed(1536), '1.5 KB/s');
    expect(formatSpeed(5 * 1024 * 1024), '5.0 MB/s');
  });
}
