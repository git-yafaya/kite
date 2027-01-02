// Kite 自己的更新: 检查新版, 下载, 打开安装界面.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/release_client.dart';
import 'daily.dart';

const _releaseKey = 'latest_release';
const _checkedKey = 'release_checked_at';

class Updates {
  Updates(this._prefs, this._installed, this._changed);

  final SharedPreferences _prefs;

  /// 已安装的版本号.
  final Future<String> Function() _installed;
  final void Function() _changed;

  AppRelease? available;

  /// 安装包的下载百分比, 没在更新时为 null.
  final progress = ValueNotifier<int?>(null);
  bool _installing = false;
  bool _disposed = false;
  Completer<void>? _resumed;

  /// 一天内不重复检查，重开后沿用上次的结果。已经装上的不再提示。
  Future<void> restore() async {
    if (_prefs.getString(_releaseKey) case final body?) {
      try {
        available = parseRelease(body, await _installed());
      } on FormatException {
        await _prefs.remove(_releaseKey);
      }
    }
  }

  Future<void> check() async {
    final (:body, :release) = await checkRelease(await _installed());
    available = release;
    if (!_disposed) _changed();
    await _prefs.setString(_releaseKey, body);
    await _prefs.setInt(_checkedKey, DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> checkDue() async {
    if (!dueDaily(_prefs.getInt(_checkedKey))) return;
    try {
      await check();
    } on UpdateException {
      // 用户没有主动操作，不打扰，下次打开再试。手动检查会显示原因。
    }
  }

  /// 下载 [available], 再用 [open] 打开安装界面.
  Future<void> install(Future<void> Function(String apk) open) async {
    final release = available;
    if (release == null || _installing || _disposed) return;
    _installing = true;
    progress.value = 0;
    try {
      final apk = await downloadRelease(release, (percent) {
        if (!_disposed) progress.value = percent;
      });
      if (_disposed) return;
      await _foreground();
      if (_disposed) return;
      await open(apk.path);
    } finally {
      _installing = false;
      if (!_disposed) progress.value = null;
    }
  }

  /// 系统不允许从后台打开安装界面, 等用户回到 Kite 再继续.
  Future<void> _foreground() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) {
      return;
    }
    final resumed = _resumed = Completer<void>();
    final listener = AppLifecycleListener(
      onResume: () {
        if (!resumed.isCompleted) resumed.complete();
      },
    );
    try {
      await resumed.future;
    } finally {
      if (identical(_resumed, resumed)) _resumed = null;
      listener.dispose();
    }
  }

  void dispose() {
    _disposed = true;
    if (_resumed case final resumed? when !resumed.isCompleted) {
      resumed.complete();
    }
    progress.dispose();
  }
}
