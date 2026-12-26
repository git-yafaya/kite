// 每个页面和弹窗在小屏, 横屏和大字体下都不能溢出. 溢出时 Flutter 会报错, 测试随之失败.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/about_page.dart';
import 'package:kite/ui/app_scope_page.dart';
import 'package:kite/ui/dialogs.dart';
import 'package:kite/ui/flow_page.dart';
import 'package:kite/ui/general_page.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/log_page.dart';
import 'package:kite/ui/node_page.dart';
import 'package:kite/ui/rule_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _longName = '一个名字特别特别长的节点 Tokyo Premium 01';

void main() {
  late AppState state;

  Future<void> load(WidgetTester tester, {bool empty = false}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async => call.method == 'versions'
          ? {'app': '0.2.0', 'core': '1.14.11'}
          : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => <Object?>[],
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({});
    state = await AppState.load();
    addTearDown(state.dispose);
    if (empty) return;
    await state.importText(
      'hy2://demo@node.example.com:443#${Uri.encodeComponent(_longName)}',
    );
    await state.saveSiteRule(
      const SiteRule(
        site: 'a-very-long-subdomain.of.some.example.com',
        direct: true,
      ),
    );
  }

  Widget dialog(void Function(BuildContext) show) => Scaffold(
    body: Builder(
      builder: (context) =>
          TextButton(onPressed: () => show(context), child: const Text('打开')),
    ),
  );

  final pages = <String, Widget Function()>{
    '首页': () => HomePage(state: state),
    '分应用': () => AppScopePage(state: state),
    '规则': () => RulePage(state: state),
    '通用': () => GeneralPage(state: state),
    '流量去向': () => FlowPage(state: state),
    '日志': () => LogPage(state: state),
    '关于': () => AboutPage(state: state),
    '编辑节点': () => NodePage(state: state, node: state.nodes.single),
    '规则弹窗': () => dialog((context) => showRuleDialog(context, state)),
    '添加弹窗': () => dialog((context) => showImportDialog(context, state)),
    '导出弹窗': () => dialog(confirmExport),
  };

  for (final (size, scale) in const [
    (Size(320, 568), 1.0),
    (Size(360, 720), 2.0),
    (Size(720, 360), 1.3),
  ]) {
    group('${size.width.toInt()}x${size.height.toInt()} 字体 $scale 倍', () {
      Future<void> pump(WidgetTester tester, Widget page) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: page,
          ),
        );
        await tester.pumpAndSettle();
      }

      for (final MapEntry(key: name, value: page) in pages.entries) {
        testWidgets(name, (tester) async {
          await load(tester);
          await pump(tester, page());
          if (find.text('打开').evaluate().isNotEmpty) {
            await tester.tap(find.text('打开'));
            await tester.pumpAndSettle();
          }
          for (final tab in ['配置', '设置']) {
            if (name != '首页') break;
            await tester.tap(find.text(tab).last);
            await tester.pumpAndSettle();
          }
        });
      }

      testWidgets('没有节点', (tester) async {
        await load(tester, empty: true);
        await pump(tester, HomePage(state: state));
      });
    });
  }
}
