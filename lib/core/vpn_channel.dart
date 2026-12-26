// 启停 VPN 和测试内核的平台通道, Kotlin 侧实现在 android/.../vpn/.
import 'dart:convert';

import 'package:flutter/services.dart';

sealed class VpnEvent {}

typedef Traffic = ({int up, int down});

/// 订阅期间同一去向新增的上行和下行字节，含连接关闭时的最后一段。
typedef FlowDelta = ({String site, String outbound, String rule, int bytes});

/// 服务统一统计通过代理节点的 TUN 流量，重开界面时也发送当前累计值。
final class TrafficSample implements VpnEvent {
  const TrafficSample(this.speed, this.total);
  final Traffic speed;
  final Traffic total;
}

/// 名称与 Kotlin 侧发送的字符串一致.
enum VpnStatus implements VpnEvent { stopped, starting, started, stopping }

/// 自动组的实际选择。节点可以重名，始终按 ID 同步。
final class AutoSelection implements VpnEvent {
  const AutoSelection(this.id);
  final String? id;
}

class VpnChannel {
  static const _method = MethodChannel('kite/vpn');
  static const _status = EventChannel('kite/vpn/status');
  static const _flows = EventChannel('kite/vpn/flows');

  /// 只在查看流量去向时订阅，取消后原生端丢弃本次记录。
  Stream<List<FlowDelta>> flows() => _flows.receiveBroadcastStream().map(
    (batch) => [
      for (final item in batch as List)
        (
          site: item['site'] as String,
          outbound: item['outbound'] as String,
          rule: item['rule'] as String,
          bytes: item['bytes'] as int,
        ),
    ],
  );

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

  /// 调用 libbox 构造并检查正式配置，不绑定端口或启动 VPN。
  Future<void> checkConfig(String configJson) async {
    try {
      await _method.invokeMethod<void>('checkConfig', configJson);
    } on PlatformException catch (error) {
      if (error.code != 'INVALID_CONFIG') rethrow;
      throw FormatException(error.message ?? '内核无法加载配置');
    }
  }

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

  /// 订阅时先收到当前状态，之后独立推送分组和流量。
  Stream<VpnEvent> get events => _status.receiveBroadcastStream().map((event) {
    if (event is String) return VpnStatus.values.byName(event);
    if (event case {'auto': final String? id}) return AutoSelection(id);
    return TrafficSample(
      (up: event['up'] as int, down: event['down'] as int),
      (up: event['totalUp'] as int, down: event['totalDown'] as int),
    );
  });
}
