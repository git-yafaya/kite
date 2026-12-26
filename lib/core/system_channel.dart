// 系统集成的平台通道: 开机自动连接, 从最近任务隐藏, 控制中心开关, 打开发布页.
import 'package:flutter/services.dart';

/// 名称与 Kotlin 侧发送的字符串一致. unsupported 表示系统不能代为添加.
enum TileResult { added, exists, declined, unsupported }

class SystemChannel {
  static const _channel = MethodChannel('kite/system');

  /// 系统会记住, 重启和升级后仍有效.
  Future<void> setConnectOnBoot(bool enabled) =>
      _channel.invokeMethod('setConnectOnBoot', enabled);

  /// 只对当前任务有效, 每次打开 App 都要重新设置.
  Future<void> setHiddenFromRecents(bool hidden) =>
      _channel.invokeMethod('setHiddenFromRecents', hidden);

  /// 弹出系统的确认框, 等用户选择后返回.
  Future<TileResult> addTile() async {
    final result = await _channel.invokeMethod<String>('addTile');
    return TileResult.values.byName(result!);
  }

  Future<bool> openRelease(Uri page) async =>
      (await _channel.invokeMethod<bool>('openRelease', page.toString()))!;
}
