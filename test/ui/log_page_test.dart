import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/log_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 把所有请求转到测试自己的端口, 不占用 App 固定的 9797.
class _RedirectTo extends HttpOverrides {
  _RedirectTo(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (_, _, _) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, port);
}

void main() {
  testWidgets('连接后显示日志, 可按级别筛选, 有条数上限, 往下翻时定格', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late HttpResponse logs;
    // 监听也要放在 runAsync 里, 否则网络事件会卡在测试的虚拟时间中.
    final server = (await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.path == '/logs') {
          logs = request.response..bufferOutput = false;
          return;
        }
        await request.response.close();
      });
      return server;
    }))!;
    HttpOverrides.global = _RedirectTo(server.port);
    addTearDown(() => HttpOverrides.global = null);

    late MockStreamHandlerEventSink status;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          status = sink;
          sink.success('stopped');
        },
      ),
    );
    SharedPreferences.setMockInitialValues({});
    final state = (await tester.runAsync(AppState.load))!;
    addTearDown(state.dispose);

    /// 等真实的网络收发完成, 再刷新界面.
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }

    void send(String type, String message) =>
        logs.writeln(jsonEncode({'type': type, 'payload': message}));

    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: LogPage(state: state),
      ),
    );
    await settle();
    expect(find.text('连接后可查看日志'), findsOneWidget);

    await tester.runAsync(() async => status.success('started'));
    await settle();
    expect(find.text('暂无日志'), findsOneWidget);

    send('info', 'i1');
    send('warn', 'w1');
    send('error', 'e1');
    await settle();
    expect(
      tester.getTopLeft(find.text('e1')).dy,
      lessThan(tester.getTopLeft(find.text('i1')).dy),
    );

    await tester.tap(find.text('警告和错误'));
    await tester.pumpAndSettle();
    expect(find.text('i1'), findsNothing);
    expect(find.text('w1'), findsOneWidget);
    await tester.tap(find.text('仅错误'));
    await tester.pumpAndSettle();
    expect(find.text('w1'), findsNothing);
    expect(find.text('e1'), findsOneWidget);

    // 只复制筛选后的, 早的在前.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.text('警告和错误'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('复制日志'));
    await tester.pumpAndSettle();
    expect(
      copied,
      matches(RegExp(r'^\d\d:\d\d:\d\d 警告 w1\n\d\d:\d\d:\d\d 错误 e1$')),
    );
    expect(find.text('日志已复制'), findsOneWidget);
    await tester.tap(find.text('仅错误'));
    await tester.pumpAndSettle();

    // 再来满额的 info, 前面的三条都该被挤掉.
    for (var i = 0; i < logLimit; i++) {
      send('info', 'n$i');
    }
    await settle();
    expect(find.text('暂无日志'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('n${logLimit - 1}'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();
    // 往下翻暂停自动滚动时显示回顶提示条.
    expect(find.text('已暂停滚动 · 点此回到最新'), findsOneWidget);
    final reading = find.text('n${logLimit - 5}');
    final before = tester.getTopLeft(reading);
    send('info', 'later');
    await settle();
    expect(tester.getTopLeft(reading), before);
    // 定格状态下输入搜索词会解除旧快照定格并回顶, 无匹配时不会残留「已暂停滚动」浮条.
    await tester.enterText(find.byType(TextField), 'nonexistent-while-held');
    await tester.pumpAndSettle();
    expect(find.text('没有符合的日志'), findsOneWidget);
    expect(find.text('已暂停滚动 · 点此回到最新'), findsNothing);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('later'), findsOneWidget);

    // 再次下翻触发暂停回顶浮条, 点按提示条一键回到最新日志并收起提示条.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(find.text('已暂停滚动 · 点此回到最新'), findsOneWidget);
    await tester.tap(find.text('已暂停滚动 · 点此回到最新'));
    await tester.pumpAndSettle();
    expect(find.text('已暂停滚动 · 点此回到最新'), findsNothing);
    expect(find.text('later'), findsOneWidget);

    // 支持按关键词搜索日志 (忽略大小写).
    await tester.enterText(find.byType(TextField), 'LATE');
    await tester.pumpAndSettle();
    expect(find.text('later'), findsOneWidget);
    expect(find.text('n${logLimit - 1}'), findsNothing);

    await tester.enterText(find.byType(TextField), 'nonexistent-keyword');
    await tester.pumpAndSettle();
    expect(find.text('没有符合的日志'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('later'), findsOneWidget);
    expect(find.text('n${logLimit - 1}'), findsOneWidget);

    // 断开后停止读取, 已有的日志还能看.
    await tester.runAsync(() async => status.success('stopped'));
    await settle();
    expect(find.text('later'), findsOneWidget);
    await tester.runAsync(() => server.close(force: true));
  });
}
