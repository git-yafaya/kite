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

  /// 一天内不重复检查，重开后沿用上次的结果。已经装上的不再提示。
  Future<void> restore() async {
    if (_prefs.getString(_releaseKey) case final body?) {
      available = parseRelease(body, await _installed());
    }
  }

  Future<void> check() async {
    final (:body, :release) = await checkRelease(await _installed());
    available = release;
    _changed();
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
    progress.value = 0;
    try {
      final apk = await downloadRelease(
        available!,
        (percent) => progress.value = percent,
      );
      await _foreground();
      await open(apk.path);
    } finally {
      progress.value = null;
    }
  }

  /// 系统不允许从后台打开安装界面, 等用户回到 Kite 再继续.
  Future<void> _foreground() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    final resumed = Completer<void>();
    final listener = AppLifecycleListener(onResume: resumed.complete);
    await resumed.future;
    listener.dispose();
  }

  void dispose() => progress.dispose();
}
