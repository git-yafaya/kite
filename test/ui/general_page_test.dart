import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/general_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppState state;
  // 系统文件界面: 保存时记下内容, 选取时返回 file, 都为 null 时相当于用户取消.
  Uint8List? saved;
  Uint8List? file;
  var saves = false;

  Future<void> open(WidgetTester tester) async {
    saved = file = null;
    saves = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/system'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('kite/backup'), (
      call,
    ) async {
      if (call.method == 'pick') return file;
      if (saves) saved = (call.arguments as Map)['bytes'] as Uint8List;
      return saves;
    });
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    SharedPreferences.setMockInitialValues({});
    state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://demo@node.example.com:443#Tokyo');
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: GeneralPage(state: state),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets('导出前先提醒, 取消就不打开保存界面, 恢复后换回备份里的节点', (tester) async {
    await open(tester);

    await tap(tester, '导出备份');
    expect(find.text('备份中有节点密码和订阅地址，请勿分享给他人。'), findsOneWidget);
    await tap(tester, '取消');
    expect(saved, isNull);

    await tap(tester, '导出备份');
    await tap(tester, '导出');
    expect(find.text('备份已导出'), findsOneWidget);

    file = saved;
    await state.removeNode(state.nodes.single.id);
    await tap(tester, '恢复备份');
    expect(find.textContaining('备份中有 1 个节点、0 条规则'), findsOneWidget);
    await tap(tester, '取消');
    expect(state.nodes, isEmpty);

    await tap(tester, '恢复备份');
    await tap(tester, '恢复');
    expect(find.text('备份已恢复'), findsOneWidget);
    expect(state.nodes.single.name, 'Tokyo');
  });

  testWidgets('有节点不可用时不导出, 说明是哪个节点', (tester) async {
    await open(tester);
    SharedPreferences.setMockInitialValues({
      'nodes': jsonEncode([
        {
          'id': 'a',
          'name': 'Tokyo',
          'outbound': {'type': 'hysteria2', 'server': 'a.example.com'},
        },
      ]),
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async => call.method == 'checkConfig'
          ? throw PlatformException(
              code: 'INVALID_CONFIG',
              message: 'initialize outbound[0]: bad port',
            )
          : null,
    );
    final broken = await AppState.load();
    addTearDown(broken.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: GeneralPage(state: broken),
      ),
    );
    await tap(tester, '导出备份');
    await tap(tester, '导出');
    expect(find.textContaining('导出失败：'), findsOneWidget);
    expect(saved, isNull);
  });

  testWidgets('系统读写失败时说明原因', (tester) async {
    await open(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kite/backup'),
      (_) async => throw PlatformException(code: 'IO', message: '没有权限访问所选文件'),
    );
    await tap(tester, '恢复备份');
    expect(find.text('没有权限访问所选文件'), findsOneWidget);
  });

  testWidgets('在系统界面里取消时不提示, 选错文件时说明原因', (tester) async {
    await open(tester);
    saves = false;

    await tap(tester, '导出备份');
    await tap(tester, '导出');
    await tap(tester, '恢复备份');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    file = utf8.encode('{"type":"vless"}');
    await tap(tester, '恢复备份');
    expect(find.text('请选择 Kite 导出的备份文件'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.nodes, hasLength(1));
  });
}
