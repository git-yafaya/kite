// 底部提示: 统一显示内核启动失败等平台错误.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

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
