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
  testWidgets('搜索并勾选应用, 返回后生效, 已卸载的从名单去掉', (tester) async {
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
      (call) async => call.method == 'icon'
          // 1x1 透明 PNG.
          ? base64.decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
            )
          : [
              {'package': 'org.browser', 'label': '浏览器', 'system': false},
              {'package': 'org.chat', 'label': '聊天', 'system': false},
              {'package': 'android.store', 'label': '商店', 'system': true},
            ],
    );
    SharedPreferences.setMockInitialValues({
      'app_scope': 'include',
      'scoped_apps': ['org.chat', 'org.removed'],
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
    expect(find.text('仅 2 个'), findsOneWidget);

    await tester.tap(find.text('分应用代理'));
    await tester.pumpAndSettle();
    expect(find.text('系统应用'), findsOneWidget);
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
    expect(state.scopedApps, contains('org.removed'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(state.appScope, AppScope.include);
    expect(state.scopedApps, {'org.chat', 'android.store'});
    expect(find.text('仅 2 个'), findsOneWidget);
  });
}
