import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/flow_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('点一行可以设规则: 去向默认选相反的, 已有规则时改为编辑', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('started')),
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/flows'),
      MockStreamHandler.inline(
        onListen: (_, sink) => sink.success([
          {'site': 'a.example', 'outbound': 'n1', 'rule': 'final', 'bytes': 10},
          {
            'site': 'b.example',
            'outbound': 'direct',
            'rule': 'rule_set=[geosite-cn geoip-cn]',
            'bytes': 20,
          },
        ]),
      ),
    );
    SharedPreferences.setMockInitialValues({
      'nodes':
          '[{"id":"n1","name":"东京 01","outbound":{"type":"hysteria2","server":"jp.example","server_port":443,"tls":{"enabled":true}}}]',
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: FlowPage(state: state),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('东京 01 · 10 B'), findsOneWidget);

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    List<(String, bool)> rules() => [
      for (final SiteRule(:site, :direct) in state.siteRules) (site, direct),
    ];

    await tap(find.text('a.example'));
    expect(find.text('添加规则'), findsOneWidget);
    await tap(find.text('保存'));
    expect(rules(), [('a.example', true)]);
    expect(find.text('规则已保存'), findsOneWidget);

    await tap(find.text('b.example'));
    await tap(find.text('保存'));
    expect(rules(), [('b.example', false), ('a.example', true)]);

    await tap(find.text('a.example'));
    expect(find.text('编辑规则'), findsOneWidget);
    await tap(find.text('删除'));
    expect(rules(), [('b.example', false)]);
    expect(find.text('规则已删除'), findsOneWidget);
  });

  testWidgets('支持「最新 / 流量」排序切换, 快速定位流量大户域名', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('started')),
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/flows'),
      MockStreamHandler.inline(
        onListen: (_, sink) => sink.success([
          {
            'site': 'small.example',
            'outbound': 'n1',
            'rule': 'final',
            'bytes': 512,
          },
          {
            'site': 'heavy.example',
            'outbound': 'n1',
            'rule': 'final',
            'bytes': 8 * 1024 * 1024,
          },
          {
            'site': 'medium.example',
            'outbound': 'direct',
            'rule': 'rule_set=[geosite-cn]',
            'bytes': 64 * 1024,
          },
        ]),
      ),
    );
    SharedPreferences.setMockInitialValues({});
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme,
        home: FlowPage(state: state),
      ),
    );
    await tester.pumpAndSettle();

    double yOf(String site) => tester.getTopLeft(find.text(site)).dy;
    // 默认按最新顺序 (后进入的 medium.example 排在最上方).
    expect(yOf('medium.example'), lessThan(yOf('heavy.example')));

    // 切换到按「流量」降序: 8.0 MB > 64.0 KB > 512 B.
    await tester.tap(find.text('流量'));
    await tester.pumpAndSettle();
    expect(yOf('heavy.example'), lessThan(yOf('medium.example')));
    expect(yOf('medium.example'), lessThan(yOf('small.example')));

    // 切回「最新」恢复原顺序.
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(yOf('medium.example'), lessThan(yOf('heavy.example')));
  });
}
