import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/labels.dart';
import 'package:kite/ui/page_header.dart';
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

  testWidgets('首页未连接时也能直接一键测延迟, 展示协议标签与最快候选三阶色', (tester) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final server = (await tester.runAsync(() async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((request) async {
        final path = request.uri.path;
        if (path.endsWith('/delay')) {
          final id = Uri.decodeComponent(path.split('/')[2]);
          final ms = id == 'fast' ? 42 : 260;
          request.response
            ..statusCode = 200
            ..write(jsonEncode({'delay': ms}));
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      return srv;
    }))!;
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = _LocalClashOverrides(server.port);
    addTearDown(() async {
      HttpOverrides.global = previousOverrides;
      await tester.runAsync(() => server.close(force: true));
    });

    final messenger = tester.binding.defaultBinaryMessenger;
    var startedTest = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'startTest') startedTest++;
      return call.method == 'versions' ? {'app': '1', 'core': '2'} : null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => const <Object>[],
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({
      'domestic_apps_excluded': true,
      'release_checked_at': DateTime.now().millisecondsSinceEpoch,
      'nodes': jsonEncode([
        {
          'id': 'mid',
          'name': '洛杉矶',
          'outbound': {
            'type': 'vless',
            'server': 'la.example',
            'server_port': 443,
            'uuid': '11111111-1111-4111-a111-111111111111',
            'tls': {'enabled': true},
          },
        },
        {
          'id': 'fast',
          'name': '东京极速',
          'outbound': {
            'type': 'hysteria2',
            'server': 'jp.example',
            'server_port': 443,
            'password': 'p',
            'tls': {'enabled': true},
          },
        },
      ]),
    });
    final state = (await tester.runAsync(AppState.load))!;
    addTearDown(state.dispose);

    Future<void> settleIo() async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    await settleIo();

    // 未连接时首页即可见 "测延迟" 按钮与协议标签.
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('自动择优'), findsOneWidget);
    expect(find.text('测延迟'), findsOneWidget);

    await tester.tap(find.text('测延迟'));
    await settleIo();

    expect(startedTest, 1);
    // 未连接时主标题保持真实 "自动" 不冒充已连接节点, 副标题提示候选节点.
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('自动 · 东京极速'), findsNothing);
    expect(find.text('自动择优 · 候选 东京极速'), findsOneWidget);
    expect(find.text('42 ms'), findsOneWidget);
    final delayButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '42 ms'),
    );
    final fg = delayButton.style?.foregroundColor?.resolve({});
    expect(fg, lightTheme.extension<KiteColors>()!.delayFast);
  });

  testWidgets('自动模式已连接但无 autoPick 时不冒充旧候选, 收到 autoPick 才显示实际节点', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late MockStreamHandlerEventSink sink;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async =>
          call.method == 'versions' ? {'app': '1', 'core': '2'} : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => const <Object>[],
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
          sink.success('stopped');
        },
      ),
    );
    SharedPreferences.setMockInitialValues({
      'domestic_apps_excluded': true,
      'release_checked_at': DateTime.now().millisecondsSinceEpoch,
      'selected': 'stale-nonexistent-id',
      'nodes': jsonEncode([
        {
          'id': 'hk',
          'name': '香港专线',
          'outbound': {
            'type': 'hysteria2',
            'server': 'hk.example',
            'server_port': 443,
            'password': 'p',
            'tls': {'enabled': true},
          },
        },
      ]),
    });
    final state = await AppState.load();
    addTearDown(state.dispose);

    // 悬空 selected ID 不抛 StateError, 安全回退显示.
    expect(activeNode(state), isNull);
    expect(selectedName(state), '自动');
    expect(selectedProtocolLabel(state), '自动择优');

    await state.select('auto');
    sink.success('started');
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    await tester.pumpAndSettle();
    state.delays['hk'] = 36;
    await tester.pump();

    // 已连接但内核尚未回报 autoPick (或全组断流 autoPick == null) 时:
    // 主标题保持 "自动", 副标题保持 "自动择优", effectiveDelayNodeId 为 null, 不冒充 36 ms!
    expect(state.autoPick, isNull);
    expect(effectiveDelayNodeId(state), isNull);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('自动 · 香港专线'), findsNothing);
    expect(find.text('自动择优'), findsOneWidget);
    expect(find.text('36 ms'), findsNothing);
    expect(find.text('测延迟'), findsOneWidget);

    // 内核汇报真实 autoPick 后才展示实际节点与延迟.
    sink.success({'auto': 'hk'});
    await tester.pumpAndSettle();
    expect(find.text('自动 · 香港专线'), findsOneWidget);
    expect(find.text('自动择优 · Hysteria2'), findsOneWidget);
    expect(find.text('36 ms'), findsOneWidget);
  });

  testWidgets('首页「测试中」胶囊点击不穿透跳去配置页, 点卡片其余区域正常跳转', (tester) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final hangTest = Completer<void>();
    var startTestCount = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'startTest') {
        startTestCount++;
        await hangTest.future;
      }
      return call.method == 'versions' ? {'app': '1', 'core': '2'} : null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => const <Object>[],
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({
      'domestic_apps_excluded': true,
      'release_checked_at': DateTime.now().millisecondsSinceEpoch,
      'nodes': jsonEncode([
        {
          'id': 'n1',
          'name': '东京 01',
          'outbound': {
            'type': 'hysteria2',
            'server': 'jp.example',
            'server_port': 443,
            'password': 'p',
            'tls': {'enabled': true},
          },
        },
      ]),
    });
    final state = await AppState.load();
    addTearDown(() {
      if (!hangTest.isCompleted) {
        hangTest.completeError(
          PlatformException(code: 'CANCEL', message: 'cancelled'),
        );
      }
      state.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    await tester.pumpAndSettle();

    // 触发测延迟进入「测试中」状态.
    await tester.tap(find.text('测延迟'));
    await tester.pump();
    expect(state.testing, isTrue);
    expect(startTestCount, 1);
    expect(find.text('测试中'), findsOneWidget);

    // 连续点击「测试中」胶囊: 既不重复发测速, 也不穿透节点卡跳去配置页!
    await tester.tap(find.text('测试中'));
    await tester.pumpAndSettle();
    expect(startTestCount, 1);
    expect(find.widgetWithText(PageHeader, 'Kite'), findsOneWidget);
    expect(find.widgetWithText(PageHeader, '配置'), findsNothing);

    // 点击节点卡其余空白/标题区域仍能正常跳去配置页 (配置页测速 Spinner 转动中用定时 pump).
    await tester.tap(find.text('自动'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(PageHeader, '配置'), findsOneWidget);
  });

  testWidgets('左右滑动或切换标签页后, 配置页保留延迟排序、搜索词与滚动位置', (tester) async {
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async =>
          call.method == 'versions' ? {'app': '1', 'core': '2'} : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => const <Object>[],
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({
      'domestic_apps_excluded': true,
      'release_checked_at': DateTime.now().millisecondsSinceEpoch,
      'nodes': jsonEncode([
        for (var i = 0; i < 14; i++)
          {
            'id': 'n$i',
            'name': i == 13 ? '东京极速 13' : '普通节点 $i',
            'outbound': {
              'type': 'hysteria2',
              'server': 'n$i.example',
              'server_port': 443,
              'password': 'p',
              'tls': {'enabled': true},
            },
          },
      ]),
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    state.delays['n13'] = 28;
    state.delays['n0'] = 320;

    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: HomePage(state: state),
      ),
    );
    await tester.pumpAndSettle();

    // 切到配置页, 开启「按延迟排序」并向下滚动列表.
    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按延迟排序'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('东京极速 13')).dy,
      lessThan(tester.getTopLeft(find.text('普通节点 0')).dy),
    );

    final scrollFinder = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
    await tester.pumpAndSettle();
    final savedOffset = tester.state<ScrollableState>(scrollFinder).position.pixels;
    expect(savedOffset, greaterThan(100));

    // 滑回首页再切去设置页, 最后回到配置页: 滚动条位置和排序状态完整保留!
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PageHeader, 'Kite'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PageHeader, '设置'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(scrollFinder).position.pixels,
      closeTo(savedOffset, 0.5),
    );

    // 输入搜索词后再滑去首页并滑回来: 搜索词与过滤结果依然保留!
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '东京极速');
    await tester.pumpAndSettle();
    expect(find.text('找到 1 / 14 个节点'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dns_rounded));
    await tester.pumpAndSettle();
    expect(find.text('找到 1 / 14 个节点'), findsOneWidget);
    expect(find.text('东京极速 13'), findsOneWidget);
  });

  test('网速单位换算', () {
    expect(formatSpeed(1023), '1023 B/s');
    expect(formatSpeed(1536), '1.5 KB/s');
    expect(formatSpeed(5 * 1024 * 1024), '5.0 MB/s');
  });
}

class _LocalClashOverrides extends HttpOverrides {
  _LocalClashOverrides(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (_, _, _) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, port);
}
