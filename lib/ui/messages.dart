// 底部提示: 内核启动失败, 订阅更新结果, 测试失败, 控制中心开关的添加结果.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';

/// 新提示直接替换旧的, 不排队.
void _show(ScaffoldMessengerState messenger, String text) => messenger
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

/// 传 messenger 而不是 context, 这样页面关闭后仍能提示.
Future<void> showVpnError(
  ScaffoldMessengerState messenger,
  Future<void> action,
) async {
  try {
    await action;
  } on ConfigNotApplied catch (error) {
    _show(messenger, '配置未生效：${error.reason}');
  } on PlatformException catch (error) {
    _show(messenger, '连接失败：${error.message}');
  }
}

Future<void> showTestError(BuildContext context, Future<void> test) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await test;
  } on ConfigNotApplied catch (error) {
    _show(messenger, '配置未生效：${error.reason}');
  } on PlatformException catch (error) {
    final reason =
        error.message?.contains('domain resolver not found: dns-remote') == true
        ? '该配置使用远程 DNS，请连接后再测'
        : error.message;
    _show(messenger, '测试失败：$reason');
  }
}

/// 添加成功和用户取消时, 系统的确认框已经说明了结果.
Future<void> showTileResult(
  ScaffoldMessengerState messenger,
  Future<TileResult> request,
) async {
  switch (await request) {
    case TileResult.added || TileResult.declined:
      return;
    case TileResult.exists:
      _show(messenger, '控制中心里已有 Kite 开关');
    case TileResult.unsupported:
      _show(messenger, '请在控制中心的编辑页面手动添加 Kite 开关');
  }
}

/// [update] 返回跳过的链接数.
Future<void> showSubscriptionResult(
  ScaffoldMessengerState messenger,
  Future<int> update,
) async {
  String text;
  try {
    final skipped = await update;
    text = skipped == 0 ? '订阅已更新' : '订阅已更新，跳过 $skipped 条不支持的链接';
  } on SubscriptionException catch (error) {
    text = '更新订阅失败：${error.message}';
  } on FormatException catch (error) {
    text = '更新订阅失败：${error.message}';
  } on ConfigNotApplied catch (error) {
    text = '订阅已保存，配置未生效：${error.reason}';
  } on PlatformException catch (error) {
    text = '订阅已更新，但重新连接失败：${error.message}';
  }
  _show(messenger, text);
}
