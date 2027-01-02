// 测延迟和出口 IP。两种测试可以并行，但只能共用相同配置的临时内核。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../core/clash_api.dart';
import '../core/exit_ip.dart';
import '../core/vpn_channel.dart';

typedef TestConfig = ({List<Node> nodes, bool connected});

class NodeTests {
  NodeTests(
    this._api,
    this._vpn,
    this._changed,
    this._prepare, {
    this.maxConcurrency = defaultMaxConcurrency,
    this.notifyInterval = defaultNotifyInterval,
  }) : assert(maxConcurrency > 0);

  /// 限制同时握手与探测的节点数，避免几十个节点瞬时并发导致蜂窝信道拥塞和延迟虚高。
  static const defaultMaxConcurrency = 10;

  /// 按 60Hz 单帧窗口合并单节点探测完成通知，抑制批量测速时的界面全量重建风暴。
  static const defaultNotifyInterval = Duration(milliseconds: 16);

  final ClashApi _api;
  final VpnChannel _vpn;
  final void Function() _changed;
  final Future<TestConfig> Function() _prepare;
  final int maxConcurrency;
  final Duration notifyInterval;

  final delays = <String, int?>{};
  final exits = <String, ExitIp?>{};
  int? _delayRevision;
  int? _exitRevision;
  bool get testing => _delayRevision != null;
  bool get testingExits => _exitRevision != null;
  int _revision = 0;
  _Session? _session;
  Timer? _notifyTimer;
  bool _notifyPending = false;
  bool _disposed = false;

  void invalidate({bool nodesChanged = false}) {
    _revision++;
    _cancelNotify();
    if (nodesChanged) {
      delays.clear();
      exits.clear();
    }
  }

  void dispose() {
    _disposed = true;
    _revision++;
    _cancelNotify();
  }

  void _notifyNow() {
    _cancelNotify();
    if (!_disposed) _changed();
  }

  void _scheduleNotify() {
    if (_disposed) return;
    if (notifyInterval <= Duration.zero) {
      _notifyNow();
      return;
    }
    _notifyPending = true;
    _notifyTimer ??= Timer(notifyInterval, _flushNotify);
  }

  void _flushNotify() {
    _notifyTimer = null;
    if (!_notifyPending || _disposed) {
      _notifyPending = false;
      return;
    }
    _notifyPending = false;
    _changed();
  }

  void _cancelNotify() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    _notifyPending = false;
  }

  Future<void> testDelays() async {
    if (_delayRevision == _revision) return;
    await _test(
      delays,
      () => _delayRevision,
      (value) => _delayRevision = value,
      _api.delay,
    );
  }

  Future<void> testExits() async {
    if (_exitRevision == _revision) return;
    await _test(
      exits,
      () => _exitRevision,
      (value) => _exitRevision = value,
      (id) => fetchExitIp(
        proxyPort: exitProxyPort,
        user: id,
        password: _api.secret,
      ),
    );
  }

  Future<void> _test<T>(
    Map<String, T?> results,
    int? Function() getRunning,
    void Function(int?) setRunning,
    Future<T?> Function(String) probe,
  ) async {
    final revision = _revision;
    setRunning(revision);
    _notifyNow();
    _Session? session;
    var primaryFailed = false;
    try {
      // 等待时若已换节点或启停 VPN，就不再开临时内核。
      final (:nodes, :connected) = await _prepare();
      if (revision != _revision || nodes.isEmpty) return;
      if (results.isNotEmpty) {
        results.clear();
        _notifyNow();
      }
      if (!connected) {
        while (_session != null &&
            (_session!.closing ||
                _session!.failed ||
                _session!.revision != revision)) {
          await _session!.closed.future;
          if (revision != _revision) return;
        }
        session = _session ??= _Session(
          revision,
          _vpn.startTest(
            jsonEncode(
              buildTestConfig(
                nodes: nodes,
                clashAddress: _api.address,
                clashSecret: _api.secret,
              ),
            ),
          ),
        );
        session.users++;
        await session.ready;
        if (revision != _revision) return;
      }
      var next = 0;
      var aborted = false;
      Future<void> worker() async {
        while (!aborted && revision == _revision && next < nodes.length) {
          final node = nodes[next++];
          try {
            final value = await probe(node.id);
            if (revision != _revision) return;
            results[node.id] = value;
            _scheduleNotify();
          } catch (_) {
            aborted = true;
            rethrow;
          }
        }
      }

      final workers = nodes.length < maxConcurrency
          ? nodes.length
          : maxConcurrency;
      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    } on IOException {
      // VPN 启停会打断进行中的本机请求。只忽略已被新配置取代的结果。
      if (revision == _revision) {
        primaryFailed = true;
        rethrow;
      }
    } on ClashApiException {
      if (revision == _revision) {
        primaryFailed = true;
        rethrow;
      }
    } on PlatformException {
      if (revision == _revision) {
        primaryFailed = true;
        rethrow;
      }
    } catch (_) {
      primaryFailed = true;
      rethrow;
    } finally {
      Object? stopError;
      StackTrace? stopStack;
      try {
        if (session != null && --session.users == 0) {
          session.closing = true;
          try {
            if (session.started) await _vpn.stopTest();
          } catch (error, stack) {
            stopError = error;
            stopStack = stack;
          } finally {
            if (identical(_session, session)) _session = null;
            session.closed.complete();
          }
        }
      } finally {
        if (getRunning() == revision) {
          setRunning(null);
          _notifyNow();
        }
      }
      if (!primaryFailed &&
          stopError != null &&
          (revision == _revision || stopError is! PlatformException)) {
        Error.throwWithStackTrace(stopError, stopStack!);
      }
    }
  }
}

class _Session {
  _Session(this.revision, Future<void> start) {
    ready = start.then(
      (_) => started = true,
      onError: (Object error, StackTrace stack) {
        failed = true;
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  final int revision;
  late final Future<void> ready;
  final closed = Completer<void>();
  int users = 0;
  bool started = false;
  bool failed = false;
  bool closing = false;
}
