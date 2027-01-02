import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/settings_tab.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// 用假的已安装应用打开设置页.
  Future<AppState> openSettings(
    WidgetTester tester, {
    required String scope,
    List<String> selected = const [],
  }) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => {'app': '1.0.0', 'core': '1.14.11'},
    );
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (call) async => switch (call.method) {
        // 1x1 透明 PNG.
        'icon' => base64.decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
        ),
        'list' => [
          {'package': 'org.browser', 'label': '浏览器', 'system': false},
          {'package': 'org.chat', 'label': '聊天', 'system': false},
          {'package': 'android.store', 'label': '商店', 'system': true},
        ],
        _ => null,
      },
    );
    SharedPreferences.setMockInitialValues({
      'app_scope': scope,
      'scoped_apps': selected,
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (_, _) => SettingsTab(state: state),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return state;
  }

  testWidgets('搜索并勾选应用, 返回后生效, 没有安装的留在名单里', (tester) async {
    final state = await openSettings(
      tester,
      scope: 'include',
      selected: ['org.chat', 'org.later'],
    );
    expect(find.text('仅 2 个'), findsOneWidget);

    await tester.tap(find.text('分应用代理'));
    await tester.pumpAndSettle();
    expect(find.text('系统应用'), findsOneWidget);
    expect(find.text('已选 2 个'), findsOneWidget);
    // 已选的排在最前.
    expect(
      tester.getTopLeft(find.text('聊天')).dy,
      lessThan(tester.getTopLeft(find.text('浏览器')).dy),
    );

    await tester.enterText(find.byType(TextField), 'STORE');
    await tester.pumpAndSettle();
    expect(find.text('聊天'), findsNothing);
    await tester.tap(find.text('商店'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 个'), findsOneWidget);
    expect(state.scopedApps, isNot(contains('android.store')));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(state.appScope, AppScope.include);
    expect(state.scopedApps, {'org.chat', 'org.later', 'android.store'});
    expect(find.text('仅 3 个'), findsOneWidget);
  });

  testWidgets('只查看不改动时, 切后台和返回都不改名单, 也不重新保存', (tester) async {
    for (final scope in AppScope.values) {
      final state = await openSettings(
        tester,
        scope: scope.name,
        selected: ['org.chat', 'org.later'],
      );
      var changes = 0;
      state.addListener(() => changes++);
      await tester.tap(find.text('分应用代理'));
      await tester.pumpAndSettle();
      for (final step in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(step);
      }
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(state.appScope, scope);
      expect(state.scopedApps, {'org.chat', 'org.later'});
      expect(changes, 0, reason: scope.name);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('范围是全部时也列出应用, 勾选后改为仅选中', (tester) async {
    final state = await openSettings(tester, scope: 'all');
    await tester.tap(find.text('分应用代理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浏览器'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(state.appScope, AppScope.include);
    expect(state.scopedApps, {'org.browser'});
  });
}
