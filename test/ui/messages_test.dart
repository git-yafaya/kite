import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/messages.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('刷新被删除订阅取消时不提示, 真的失败才提示', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final messenger = tester.state<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger),
    );
    Future<int> fail(SubscriptionException error) async => throw error;

    await showSubscriptionResult(
      messenger,
      fail(const SubscriptionCancelled('订阅已删除')),
    );
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);

    await showSubscriptionResult(
      messenger,
      fail(const SubscriptionException('连接超时')),
    );
    await tester.pump();
    expect(find.text('更新订阅失败：连接超时'), findsOneWidget);
  });
}
