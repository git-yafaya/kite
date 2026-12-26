// 读取已安装应用的平台通道, Kotlin 侧实现在 android/.../apps/.
import 'package:flutter/services.dart';

typedef InstalledApp = ({String package, String label, bool system});

class InstalledApps {
  static const _channel = MethodChannel('kite/apps');

  /// 能联网的应用, 已按名称排好序.
  Future<List<InstalledApp>> list() async {
    final apps = await _channel.invokeListMethod<Map<Object?, Object?>>('list');
    return [
      for (final app in apps!)
        (
          package: app['package']! as String,
          label: app['label']! as String,
          system: app['system']! as bool,
        ),
    ];
  }

  /// PNG 图标.
  Future<Uint8List> icon(String package) async =>
      (await _channel.invokeMethod<Uint8List>('icon', package))!;
}
