// 只在页面打开且已连接时读取内核推送的数据, 断开就停, 重新连上再接着读.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';

mixin ConnectedStream<W extends StatefulWidget, T> on State<W> {
  StreamSubscription<T>? _subscription;

  AppState get source;
  Stream<T> open();
  void onData(T data);
  void onDisconnected() {}

  bool get connected => _subscription != null;

  @override
  void initState() {
    super.initState();
    source.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    source.removeListener(_follow);
    _subscription?.cancel();
    super.dispose();
  }

  void _follow() {
    final started = source.status == VpnStatus.started;
    if (started == connected) return;
    setState(() {
      if (started) {
        _subscription = open().listen(
          (data) => setState(() => onData(data)),
          onError: (_) {},
        );
      } else {
        _subscription!.cancel();
        _subscription = null;
        onDisconnected();
      }
    });
  }
}
