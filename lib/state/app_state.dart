// App 状态: 持久化节点和设置, 协调 VPN 启停与 clash_api. 界面只和这里打交道.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/node.dart';
import '../config/node_parser.dart';
import '../config/singbox_config.dart';
import '../core/clash_api.dart';
import '../core/vpn_channel.dart';

export '../core/clash_api.dart' show Traffic;
export '../core/vpn_channel.dart' show VpnStatus;

/// 网速曲线保留的点数, 内核每秒推送一次.
const trafficHistoryLength = 60;

const _clashAddress = '127.0.0.1:9797';
const _nodesKey = 'nodes';
const _selectedKey = 'selected';
const _modeKey = 'mode';
const _secretKey = 'clash_secret';

class AppState extends ChangeNotifier {
  AppState._(this._prefs, this._vpn, this._api)
    : _nodes = [
        for (final json
            in jsonDecode(_prefs.getString(_nodesKey) ?? '[]') as List)
          Node.fromJson(json as Map<String, dynamic>),
      ],
      _selected = _prefs.getString(_selectedKey) ?? autoTag,
      _mode = RouteMode.values.byName(
        _prefs.getString(_modeKey) ?? RouteMode.rule.name,
      ) {
    _statusSubscription = _vpn.status.listen(_onStatus);
  }

  static Future<AppState> load() async {
    final prefs = await SharedPreferences.getInstance();
    var secret = prefs.getString(_secretKey);
    if (secret == null) {
      // 其他应用也能访问 127.0.0.1, 所以密钥必须随机.
      final random = Random.secure();
      secret = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
      await prefs.setString(_secretKey, secret);
    }
    final api = ClashApi(address: _clashAddress, secret: secret);
    return AppState._(prefs, VpnChannel(), api);
  }

  final SharedPreferences _prefs;
  final VpnChannel _vpn;
  final ClashApi _api;
  late final StreamSubscription<VpnStatus> _statusSubscription;
  StreamSubscription<Traffic>? _trafficSubscription;

  List<Node> _nodes;
  String _selected;
  RouteMode _mode;
  VpnStatus _status = VpnStatus.stopped;

  /// 每次状态变化加一, 用来识别等待期间已经过期的回调.
  int _statusRevision = 0;
  List<Traffic> _trafficHistory = const [];
  String? _autoPick;
  bool _testing = false;
  final _delays = <String, int?>{};

  List<Node> get nodes => _nodes;

  /// 选中的节点 id, 或 [autoTag].
  String get selected => _selected;
  RouteMode get mode => _mode;
  VpnStatus get status => _status;

  /// 最近的网速, 最新的在最后; 未连接时为空.
  List<Traffic> get trafficHistory => _trafficHistory;
  bool get testing => _testing;

  /// 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, int?> get delays => _delays;

  /// 选中 "自动" 时内核实际使用的节点.
  Node? get autoPick =>
      _nodes.where((node) => node.id == _autoPick).firstOrNull;

  Future<void> connect() => _vpn.start(
    jsonEncode(
      buildConfig(
        nodes: _nodes,
        selected: _selected,
        clashAddress: _clashAddress,
        clashSecret: _api.secret,
      ),
    ),
  );

  Future<void> disconnect() => _vpn.stop();

  Future<void> setMode(RouteMode mode) async {
    _mode = mode;
    notifyListeners();
    await _prefs.setString(_modeKey, mode.name);
    if (_status == VpnStatus.started) await _api.setMode(mode.clashName);
  }

  Future<void> select(String tag) async {
    _selected = tag;
    notifyListeners();
    await _prefs.setString(_selectedKey, tag);
    if (_status == VpnStatus.started) await _api.select(proxyTag, tag);
  }

  /// 内容有误时抛 FormatException.
  Future<void> importText(String text) =>
      _updateNodes([..._nodes, ...parseNodes(text)]);

  /// 按 id 覆盖已有节点, 没有则追加.
  Future<void> saveNode(Node node) {
    final index = _nodes.indexWhere((other) => other.id == node.id);
    return _updateNodes(
      index < 0 ? [..._nodes, node] : ([..._nodes]..[index] = node),
    );
  }

  Future<void> removeNode(String id) async {
    if (_selected == id) {
      _selected = autoTag;
      await _prefs.setString(_selectedKey, autoTag);
    }
    await _updateNodes([
      for (final node in _nodes)
        if (node.id != id) node,
    ]);
  }

  Future<void> testDelays() async {
    _testing = true;
    _delays.clear();
    notifyListeners();
    try {
      await Future.wait([
        for (final node in _nodes)
          _api.delay(node.id).then((delay) {
            _delays[node.id] = delay;
            notifyListeners();
          }),
      ]);
      _autoPick = await _api.selected(autoTag);
    } finally {
      _testing = false;
      notifyListeners();
    }
  }

  Future<void> _updateNodes(List<Node> nodes) async {
    _nodes = nodes;
    notifyListeners();
    await _prefs.setString(_nodesKey, jsonEncode(nodes));
    if (_status != VpnStatus.started) return;
    // 节点写在内核配置里, 改动后要重载才生效.
    await (nodes.isEmpty ? disconnect() : connect());
  }

  Future<void> _onStatus(VpnStatus status) async {
    _status = status;
    final revision = ++_statusRevision;
    if (status != VpnStatus.started) {
      unawaited(_trafficSubscription?.cancel());
      _trafficSubscription = null;
      _trafficHistory = const [];
      _autoPick = null;
      _delays.clear();
    }
    notifyListeners();
    if (status != VpnStatus.started) return;

    // 内核会恢复它自己缓存的模式和节点, 以 App 里的选择为准覆盖一次.
    await _api.setMode(_mode.clashName);
    await _api.select(proxyTag, _selected);
    final autoPick = await _api.selected(autoTag);
    if (revision != _statusRevision) return;
    _autoPick = autoPick;
    _trafficSubscription = _api.traffic().listen((traffic) {
      final overflow = _trafficHistory.length + 1 - trafficHistoryLength;
      _trafficHistory = [..._trafficHistory.skip(max(0, overflow)), traffic];
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _statusSubscription.cancel();
    _trafficSubscription?.cancel();
    _api.close();
    super.dispose();
  }
}
