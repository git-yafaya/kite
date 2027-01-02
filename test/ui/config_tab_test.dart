import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/config_tab.dart';
import 'package:kite/ui/sliding_selector.dart';
import 'package:kite/ui/sliding_thumb.dart';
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

  testWidgets('按延迟排序将极速节点置顶、未测与超时沉底且不破坏底层顺序，支持快速搜索过滤', (tester) async {
    tester.view.physicalSize = const Size(390, 820);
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
      'nodes': jsonEncode([
        {
          'id': 'timeout',
          'name': '大阪备用',
          'outbound': {'type': 'vless', 'server': 'osaka.example'},
        },
        {
          'id': 'slow',
          'name': '法兰克福',
          'outbound': {'type': 'vless', 'server': 'de.example'},
        },
        {
          'id': 'untested',
          'name': '首尔未测',
          'outbound': {'type': 'hysteria2', 'server': 'kr.example'},
        },
        {
          'id': 'mid',
          'name': '洛杉矶',
          'outbound': {'type': 'vless', 'server': 'us.example'},
        },
        {
          'id': 'fast',
          'name': '香港专线',
          'outbound': {'type': 'hysteria2', 'server': 'hk.example'},
        },
      ]),
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    state.delays.addAll({'timeout': null, 'slow': 480, 'mid': 210, 'fast': 38});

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
    await tester.pumpAndSettle();

    // 未连接但已有测速结果时，「自动」行智能提示最快候选节点.
    expect(find.text('最快候选 · 香港专线'), findsOneWidget);
    // 三阶语义延迟色校验: 38ms 翠碧色, 210ms 琥珀色, 480ms 与超时为朱砂红.
    final palette = lightTheme.extension<KiteColors>()!;
    expect(
      tester.widget<Text>(find.text('38 ms').last).style?.color,
      palette.delayFast,
    );
    expect(
      tester.widget<Text>(find.text('210 ms')).style?.color,
      palette.delayMedium,
    );
    expect(
      tester.widget<Text>(find.text('480 ms')).style?.color,
      palette.delaySlow,
    );
    expect(
      tester.widget<Text>(find.text('超时')).style?.color,
      palette.delaySlow,
    );

    double yOf(String name) => tester.getTopLeft(find.text(name)).dy;

    // 默认按存储顺序展示.
    expect(yOf('大阪备用'), lessThan(yOf('香港专线')));

    // 开启「按延迟排序」: 38ms < 210ms < 480ms < 未测 < 超时, 且底层存储顺序不变.
    await tester.tap(find.text('按延迟排序'));
    await tester.pumpAndSettle();
    expect(yOf('香港专线'), lessThan(yOf('洛杉矶')));
    expect(yOf('洛杉矶'), lessThan(yOf('法兰克福')));
    expect(yOf('法兰克福'), lessThan(yOf('首尔未测')));
    expect(yOf('首尔未测'), lessThan(yOf('大阪备用')));
    expect(
      [for (final n in state.nodes) n.id],
      ['timeout', 'slow', 'untested', 'mid', 'fast'],
    );

    // 再点一次恢复原顺序.
    await tester.tap(find.text('按延迟排序'));
    await tester.pumpAndSettle();
    expect(yOf('大阪备用'), lessThan(yOf('香港专线')));

    // 点搜索图标展开搜索框, 按协议或名称秒搜.
    await tester.tap(find.byTooltip('搜索节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'hysteria2');
    await tester.pumpAndSettle();
    expect(find.text('找到 2 / 5 个节点'), findsOneWidget);
    expect(find.text('香港专线'), findsOneWidget);
    expect(find.text('首尔未测'), findsOneWidget);
    expect(find.text('法兰克福'), findsNothing);

    await tester.enterText(find.byType(TextField), '火星节点');
    await tester.pumpAndSettle();
    expect(find.text('没有符合的节点'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('共 5 个节点'), findsOneWidget);
    expect(find.text('法兰克福'), findsOneWidget);
  });

  testWidgets('8 节点自动展开搜索并输入关键词后删至 7 节点, 搜索框绝不隐藏困死过滤词', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 820);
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
      'nodes': jsonEncode([
        for (var i = 0; i < 8; i++)
          {
            'id': 'n$i',
            'name': i < 2 ? 'HK-$i' : 'JP-$i',
            'outbound': {
              'type': 'hysteria2',
              'server': 'n$i.example',
              'server_port': 443,
              'tls': {'enabled': true},
            },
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
    await tester.pumpAndSettle();

    // 8 个节点时搜索框默认展开.
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hk');
    await tester.pumpAndSettle();
    expect(find.text('找到 2 / 8 个节点'), findsOneWidget);

    // 删掉 1 个节点使总数从 8 降到 7 (< _autoExpandSearchThreshold): 搜索框必须保留可见!
    await state.removeNode('n0');
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('找到 1 / 7 个节点'), findsOneWidget);
    expect(find.text('HK-1'), findsOneWidget);

    // 点清空按钮仍能正常恢复全部 7 个节点且搜索框不闪烁消失.
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('共 7 个节点'), findsOneWidget);
    expect(find.text('JP-2'), findsOneWidget);
  });

  testWidgets('SlidingThumb 在单选项或空选项下不产生 NaN 崩溃', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              SlidingSelector<int>(
                options: const {0: '唯一选项'},
                value: 0,
                onChanged: (_) {},
              ),
              const SizedBox(
                height: 40,
                child: SlidingThumb(index: 0, count: 0),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('唯一选项'), findsOneWidget);
  });
}
