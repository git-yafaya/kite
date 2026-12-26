import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/connect_card.dart';
import 'package:kite/ui/speed_card.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget card) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(
            textScaler: TextScaler.linear(1.5),
            disableAnimations: true,
          ),
          child: Material(child: Center(child: card)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('连接卡片: 切换途中不能点, 大字体不溢出', (tester) async {
    var taps = 0;
    for (final (status, label, tappable) in [
      (VpnStatus.stopped, '未连接', true),
      (VpnStatus.starting, '正在连接', false),
      (VpnStatus.started, '已连接', true),
      (VpnStatus.stopping, '正在断开', false),
    ]) {
      taps = 0;
      await show(tester, ConnectCard(status: status, onPressed: () => taps++));
      await tester.tap(find.text(label));
      expect(taps, tappable ? 1 : 0, reason: label);
      // 读屏时整张卡片是一个按钮, 依次读状态, 动作.
      final semantics = tester.getSemantics(find.text(label));
      expect(semantics.label, startsWith('$label\n'));
      expect(semantics.value, isEmpty);
    }
  });

  testWidgets('网速卡片: 没有数据和数据满时都能画', (tester) async {
    for (final history in <List<Traffic>>[
      const [],
      [
        for (var i = 0; i < trafficHistoryLength; i++)
          (up: i * 1000, down: 999 * 1024 * 1024),
      ],
    ]) {
      await show(
        tester,
        SpeedCard(history: history, total: (up: 1536, down: 5 << 30)),
      );
      expect(tester.takeException(), isNull);
    }
    expect(find.textContaining('999.0 MB/s'), findsOneWidget);
    expect(find.text('共 5.0 GB'), findsOneWidget);
    expect(find.text('共 1.5 KB'), findsOneWidget);
  });
}
