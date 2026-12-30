// 配置只有一个生效入口。启动、重载或断开期间积累的改动，在服务稳定后合并处理。
import 'dart:async';

import '../config/singbox_config.dart';
import '../core/clash_api.dart';
import '../core/vpn_channel.dart';

typedef LaunchConfig = ({
  String json,
  Map<String, String> names,
  RouteMode mode,
  String selected,
});

/// [save] 只保存启动配置, 不影响正在运行的内核.
enum VpnChange { save, connect, reload, mode, selection }

class VpnController {
  VpnController(this._vpn, this._api, this._snapshot);

  final VpnChannel _vpn;
  final ClashApi _api;
  final Future<LaunchConfig?> Function() _snapshot;

  VpnStatus status = VpnStatus.stopped;
  final _initial = Completer<void>();
  Future<void> get statusKnown => _initial.future;
  Completer<void>? _transition;

  /// 首次收到已连接或未连接只是确认初值。正在启停或已知状态发生改变时返回 true。
  bool onStatus(VpnStatus value) {
    final changed = _initial.isCompleted && status != value;
    status = value;
    if (!_initial.isCompleted) _initial.complete();
    if (value == VpnStatus.starting || value == VpnStatus.stopping) {
      _transition ??= Completer<void>();
    } else {
      _transition?.complete();
      _transition = null;
    }
    return changed || _transition != null;
  }

  final _changes = <VpnChange>{};
  Future<void>? _pending;
  late Future<void> _idle = statusKnown;

  Future<void> apply(VpnChange change) {
    _changes.add(change);
    return _pending ??= _flush();
  }

  Future<void> _flush() async {
    // 平台的 start 会等授权和内核启动完成。请求发出至收到 starting 之间也不能并发写。
    await _idle;
    while (_transition != null) {
      await _transition!.future;
    }
    final done = Completer<void>();
    _idle = done.future;
    _pending = null;
    final changes = {..._changes};
    _changes.clear();
    try {
      final config = await _snapshot();
      final running = status == VpnStatus.started;
      if (config == null) {
        await _vpn.clearConfig();
        if (running) await _vpn.stop();
        return;
      }
      if (changes.contains(VpnChange.connect) ||
          running && changes.contains(VpnChange.reload)) {
        // start 已经保存配置，Kotlin 会把选择和模式应用到新实例。
        await _vpn.start(config.json, config.names);
        return;
      }
      await _vpn.saveConfig(config.json, config.names);
      if (!running) return;
      if (changes.contains(VpnChange.mode)) {
        await _api.setMode(config.mode.clashName);
      }
      if (changes.contains(VpnChange.selection)) {
        await _api.select(proxyTag, config.selected);
      }
    } finally {
      done.complete();
    }
  }
}
