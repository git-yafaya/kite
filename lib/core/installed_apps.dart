// 读取已安装应用的平台通道, Kotlin 侧实现在 android/.../apps/.
import 'package:flutter/services.dart';

typedef InstalledApp = ({String package, String label, bool system});

class InstalledApps {
  static const _channel = MethodChannel('kite/apps');

  Future<List<InstalledApp>>? _list;
  final _icons = <String, Future<Uint8List>>{};

  /// 能联网的应用, 已按名称排好序. 会话内缓存, 失败时清除以便重试.
  Future<List<InstalledApp>> list() {
    final cached = _list;
    if (cached != null) return cached;
    late final Future<List<InstalledApp>> task;
    task = _loadList().catchError((Object error, StackTrace stack) {
      if (identical(_list, task)) _list = null;
      Error.throwWithStackTrace(error, stack);
    });
    return _list = task;
  }

  Future<List<InstalledApp>> _loadList() async {
    final apps = await _channel.invokeListMethod<Map<Object?, Object?>>('list');
    return List.unmodifiable([
      for (final app in apps!)
        (
          package: app['package']! as String,
          label: app['label']! as String,
          system: app['system']! as bool,
        ),
    ]);
  }

  /// PNG 图标. 按包名做会话内缓存, 失败时移除以便重试.
  Future<Uint8List> icon(String package) {
    final cached = _icons[package];
    if (cached != null) return cached;
    late final Future<Uint8List> task;
    task = _loadIcon(package).catchError((Object error, StackTrace stack) {
      if (identical(_icons[package], task)) _icons.remove(package);
      Error.throwWithStackTrace(error, stack);
    });
    return _icons[package] = task;
  }

  Future<Uint8List> _loadIcon(String package) async =>
      (await _channel.invokeMethod<Uint8List>('icon', package))!;
}
