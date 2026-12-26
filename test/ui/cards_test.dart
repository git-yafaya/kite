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
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Material(child: Center(child: card)),
        ),
      ),
    );
    // 切换途中圆钮外圈一直在转, 不能用 pumpAndSettle.
    await tester.pump(const Duration(seconds: 1));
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
      await show(
        tester,
        ConnectCard(
          status: status,
          nodeName: '一个名字特别特别长的测试节点',
          onPressed: () => taps++,
        ),
      );
      await tester.tap(find.text(label));
      expect(taps, tappable ? 1 : 0, reason: label);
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
      await show(tester, SpeedCard(history: history));
      expect(tester.takeException(), isNull);
    }
    expect(find.textContaining('999.0 MB/s'), findsOneWidget);
  });
}
