// 启停 VPN 和测试内核的平台通道, Kotlin 侧实现在 android/.../vpn/.
import 'dart:convert';

import 'package:flutter/services.dart';

/// 名称与 Kotlin 侧发送的字符串一致.
enum VpnStatus { stopped, starting, started, stopping }

class VpnChannel {
  static const _method = MethodChannel('kite/vpn');
  static const _status = EventChannel('kite/vpn/status');

  /// [nodeNames] 是节点 id 到名称, 通知和控制中心开关显示用.
  /// 用户拒绝授权或内核启动失败时抛 PlatformException.
  Future<void> start(String configJson, Map<String, String> nodeNames) =>
      _method.invokeMethod('start', _launchArguments(configJson, nodeNames));

  /// 更新不经过 App 启动时 (控制中心开关, 开机) 用的配置. [start] 会自动保存, 不用再调.
  Future<void> saveConfig(String configJson, Map<String, String> nodeNames) =>
      _method.invokeMethod(
        'saveConfig',
        _launchArguments(configJson, nodeNames),
      );

  Future<void> clearConfig() => _method.invokeMethod('clearConfig');

  static Map<String, String> _launchArguments(
    String configJson,
    Map<String, String> nodeNames,
  ) => {'config': configJson, 'nodeNames': jsonEncode(nodeNames)};

  Future<void> stop() => _method.invokeMethod('stop');

  /// 启动只用来测节点的内核, 不开启 VPN. 已连接时不能调. 启动失败时抛 PlatformException.
  /// 之后启动 VPN 会先关掉它.
  Future<void> startTest(String configJson) =>
      _method.invokeMethod('startTest', configJson);

  Future<void> stopTest() => _method.invokeMethod('stopTest');

  Future<({String app, String core})> versions() async {
    final versions = await _method.invokeMapMethod<String, String>('versions');
    return (app: versions!['app']!, core: versions['core']!);
  }

  /// 订阅后先收到一次当前状态.
  Stream<VpnStatus> get status => _status.receiveBroadcastStream().map(
    (name) => VpnStatus.values.byName(name as String),
  );
}
