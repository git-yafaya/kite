import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('没有节点也能进设置, 切换外观, 在关于页看到版本号', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => {'app': '1.2.3', 'core': '1.14.11'},
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/system'),
      (call) async => call.method == 'addTile' ? 'exists' : null,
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

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色'));
    expect(state.appearance.value, Appearance.dark);

    await tester.tap(find.text('通用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从最近任务中隐藏'));
    await tester.pump();
    expect(state.hiddenFromRecents, isTrue);
    await tester.tap(find.text('添加控制中心开关'));
    await tester.pumpAndSettle();
    expect(find.text('控制中心里已有 Kite 开关'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('关于'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.text('1.2.3'), findsOneWidget);
    expect(find.text('1.14.11'), findsOneWidget);
  });
}
