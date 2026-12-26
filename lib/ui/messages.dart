// 底部提示: 内核启动失败, 订阅更新结果.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';

/// 传 messenger 而不是 context, 这样页面关闭后仍能提示.
Future<void> showVpnError(
  ScaffoldMessengerState messenger,
  Future<void> action,
) async {
  try {
    await action;
  } on PlatformException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('连接失败：${error.message}')));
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
  } on PlatformException catch (error) {
    text = '订阅已更新，但重新连接失败：${error.message}';
  }
  messenger.showSnackBar(SnackBar(content: Text(text)));
}
