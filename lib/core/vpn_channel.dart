// 启停 VPN 的平台通道, Kotlin 侧实现在 android/.../vpn/.
import 'package:flutter/services.dart';

/// 名称与 Kotlin 侧发送的字符串一致.
enum VpnStatus { stopped, starting, started, stopping }

class VpnChannel {
  static const _method = MethodChannel('kite/vpn');
  static const _status = EventChannel('kite/vpn/status');

  /// 用户拒绝授权或内核启动失败时抛 PlatformException.
  Future<void> start(String configJson) =>
      _method.invokeMethod('start', configJson);

  Future<void> stop() => _method.invokeMethod('stop');

  Future<({String app, String core})> versions() async {
    final versions = await _method.invokeMapMethod<String, String>('versions');
    return (app: versions!['app']!, core: versions['core']!);
  }

  /// 订阅后先收到一次当前状态.
  Stream<VpnStatus> get status => _status.receiveBroadcastStream().map(
    (name) => VpnStatus.values.byName(name as String),
  );
}
