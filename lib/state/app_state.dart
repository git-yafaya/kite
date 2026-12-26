// App 状态: 持久化节点和设置, 协调 VPN 启停与 clash_api. 界面只和这里打交道.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/node.dart';
import '../config/node_parser.dart';
import '../config/singbox_config.dart';
import '../config/site_rule.dart';
import '../config/subscription.dart';
import '../core/clash_api.dart';
import '../core/exit_ip.dart';
import '../core/installed_apps.dart';
import '../core/subscription_client.dart';
import '../core/system_channel.dart';
import '../core/vpn_channel.dart';
import 'flow_log.dart';

export '../core/clash_api.dart' show LogEntry, LogLevel, Traffic;
export '../core/exit_ip.dart' show ExitIp;
export '../core/installed_apps.dart' show InstalledApp;
export '../core/subscription_client.dart' show SubscriptionException;
export '../core/system_channel.dart' show TileResult;
export '../core/vpn_channel.dart' show VpnStatus;
export 'flow_log.dart' show DirectReason, SiteFlow;

/// 网速曲线保留的点数, 内核每秒推送一次.
const trafficHistoryLength = 60;

/// 界面用浅色还是深色.
enum Appearance { system, light, dark }

const _clashAddress = '127.0.0.1:9797';
const _nodesKey = 'nodes';
const _subscriptionsKey = 'subscriptions';
const _selectedKey = 'selected';
const _modeKey = 'mode';
const _appScopeKey = 'app_scope';
const _scopedAppsKey = 'scoped_apps';
const _siteRulesKey = 'site_rules';
const _blockAdsKey = 'block_ads';
const _appearanceKey = 'appearance';
const _connectOnBootKey = 'connect_on_boot';
const _connectOnLaunchKey = 'connect_on_launch';
const _hiddenFromRecentsKey = 'hidden_from_recents';
const _secretKey = 'clash_secret';

const Traffic _noTraffic = (up: 0, down: 0);

class AppState extends ChangeNotifier {
  AppState._(this._prefs, this._vpn, this._api)
    : _nodes = [
        for (final json
            in jsonDecode(_prefs.getString(_nodesKey) ?? '[]') as List)
          Node.fromJson(json as Map<String, dynamic>),
      ],
      _subscriptions = [
        for (final json
            in jsonDecode(_prefs.getString(_subscriptionsKey) ?? '[]') as List)
          Subscription.fromJson(json as Map<String, dynamic>),
      ],
      _selected = _prefs.getString(_selectedKey) ?? autoTag,
      _mode = RouteMode.values.byName(
        _prefs.getString(_modeKey) ?? RouteMode.rule.name,
      ),
      _appScope = AppScope.values.byName(
        _prefs.getString(_appScopeKey) ?? AppScope.all.name,
      ),
      _scopedApps = {...?_prefs.getStringList(_scopedAppsKey)},
      _siteRules = [
        for (final json
            in jsonDecode(_prefs.getString(_siteRulesKey) ?? '[]') as List)
          SiteRule.fromJson(json as Map<String, dynamic>),
      ],
      _blockAds = _prefs.getBool(_blockAdsKey) ?? false,
      _connectOnBoot = _prefs.getBool(_connectOnBootKey) ?? false,
      _connectOnLaunch = _prefs.getBool(_connectOnLaunchKey) ?? false,
      _hiddenFromRecents = _prefs.getBool(_hiddenFromRecentsKey) ?? false,
      _appearance = ValueNotifier(
        Appearance.values.byName(
          _prefs.getString(_appearanceKey) ?? Appearance.system.name,
        ),
      ) {
    _statusSubscription = _vpn.events.listen(_onEvent);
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
    final state = AppState._(prefs, VpnChannel(), api);
    if (state._hiddenFromRecents) {
      await state._system.setHiddenFromRecents(true);
    }
    return state;
  }

  final SharedPreferences _prefs;
  final VpnChannel _vpn;
  final ClashApi _api;
  late final StreamSubscription<VpnEvent> _statusSubscription;
  StreamSubscription<Traffic>? _trafficSubscription;

  List<Node> _nodes;
  List<Subscription> _subscriptions;
  final _refreshing = <String>{};
  String _selected;
  RouteMode _mode;
  final _installedApps = InstalledApps();
  final _system = SystemChannel();
  AppScope _appScope;
  Set<String> _scopedApps;
  List<SiteRule> _siteRules;
  bool _blockAds;
  bool _connectOnBoot;
  bool _connectOnLaunch;
  bool _hiddenFromRecents;
  final ValueNotifier<Appearance> _appearance;
  VpnStatus _status = VpnStatus.stopped;

  /// 收到平台侧的第一个状态后完成, 在那之前 [_status] 只是初值.
  final _statusKnown = Completer<void>();

  /// 每次状态变化加一, 用来识别等待期间已经过期的回调.
  int _statusRevision = 0;

  /// 状态或节点每次变化加一, 正在进行的测试随之作废.
  int _testRevision = 0;
  int _testKernelUsers = 0;
  late Future<void> _testKernel;
  List<Traffic> _trafficHistory = const [];
  Traffic _trafficTotal = _noTraffic;
  String? _autoPick;
  bool _testing = false;
  final _delays = <String, int?>{};
  bool _testingExits = false;
  final _exits = <String, ExitIp?>{};

  List<Node> get nodes => _nodes;
  List<Subscription> get subscriptions => _subscriptions;

  /// 正在刷新的订阅 id.
  Set<String> get refreshing => _refreshing;

  /// 选中的节点 id, 或 [autoTag].
  String get selected => _selected;
  RouteMode get mode => _mode;
  VpnStatus get status => _status;

  AppScope get appScope => _appScope;

  /// [appScope] 针对的应用包名.
  Set<String> get scopedApps => _scopedApps;

  /// 自己指定的规则, 新加的在前.
  List<SiteRule> get siteRules => _siteRules;

  /// 是否拦截广告, 只在规则模式下生效.
  bool get blockAds => _blockAds;

  bool get connectOnBoot => _connectOnBoot;
  bool get connectOnLaunch => _connectOnLaunch;
  bool get hiddenFromRecents => _hiddenFromRecents;

  /// 单独通知, 免得每秒的网速更新连带重建整个 App.
  ValueListenable<Appearance> get appearance => _appearance;

  /// App 和内核的版本号.
  late final Future<({String app, String core})> versions = _vpn.versions();

  /// 最近的网速, 最新的在最后; 未连接时为空.
  List<Traffic> get trafficHistory => _trafficHistory;

  /// 这次连接以来的总流量, 断开后归零.
  Traffic get trafficTotal => _trafficTotal;
  bool get testing => _testing;

  /// 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, int?> get delays => _delays;
  bool get testingExits => _testingExits;

  /// 各节点的出口 IP. 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, ExitIp?> get exits => _exits;

  /// 选中 "自动" 时内核实际使用的节点.
  Node? get autoPick =>
      _nodes.where((node) => node.id == _autoPick).firstOrNull;

  Future<void> connect() => _vpn.start(_configJson(), _nodeNames());

  /// 界面显示后调用一次, 按设置自动连接.
  Future<void> launched() async {
    await _statusKnown.future;
    if (_connectOnLaunch && _nodes.isNotEmpty && _status == VpnStatus.stopped) {
      await connect();
    }
  }

  Map<String, String> _nodeNames() => {
    for (final node in _nodes) node.id: node.name,
  };

  String _configJson() => jsonEncode(
    buildConfig(
      nodes: _nodes,
      selected: _selected,
      mode: _mode,
      clashAddress: _clashAddress,
      clashSecret: _api.secret,
      appScope: _appScope,
      scopedApps: _scopedApps,
      siteRules: _siteRules,
      blockAds: _blockAds,
    ),
  );

  /// 控制中心开关和开机启动不经过 App, 写进内核配置的设置变动后都要调一次, 让它们用上最新的.
  Future<void> _saveLaunchConfig() => _nodes.isEmpty
      ? _vpn.clearConfig()
      : _vpn.saveConfig(_configJson(), _nodeNames());

  Future<void> disconnect() => _vpn.stop();

  /// 实时日志, 只有连接后才能读.
  Stream<LogEntry> logs() => _api.logs();

  /// 从订阅时起的流量去向, 每秒更新, 只有连接后才能读.
  Stream<List<SiteFlow>> flows() {
    final log = FlowLog();
    var reads = 0;
    // 读得勤才不漏短连接, 界面每秒更新一次就够.
    return _api
        .connections()
        .map((connections) {
          log.update([
            for (final connection in connections)
              if (connection.inbound != exitProxyTag) connection,
          ]);
          return log.flows;
        })
        .where((_) => reads++ % 5 == 0);
  }

  Future<void> setMode(RouteMode mode) async {
    _mode = mode;
    notifyListeners();
    await _prefs.setString(_modeKey, mode.name);
    await _saveLaunchConfig();
    if (_status == VpnStatus.started) await _api.setMode(mode.clashName);
  }

  Future<List<InstalledApp>> installedApps() => _installedApps.list();

  Future<Uint8List> appIcon(String package) => _installedApps.icon(package);

  Future<void> setAppScope(AppScope scope, Set<String> apps) async {
    final sameApps = setEquals(apps, _scopedApps);
    if (scope == _appScope && sameApps) return;
    // 一直是 "全部" 时名单不起作用, 不用重载内核.
    final reload =
        _status == VpnStatus.started &&
        (scope != _appScope || scope != AppScope.all);
    _appScope = scope;
    _scopedApps = apps;
    notifyListeners();
    await _prefs.setString(_appScopeKey, scope.name);
    await _prefs.setStringList(_scopedAppsKey, [...apps]);
    await _saveLaunchConfig();
    if (reload) await connect();
  }

  /// [old] 是正在编辑的那条, 新规则留在它的位置. 同一网址只留一条.
  Future<void> saveSiteRule(SiteRule rule, {SiteRule? old}) {
    final same = _siteRules.where((other) => other.site == rule.site);
    final replaced = old ?? same.firstOrNull;
    return _updateSiteRules([
      if (replaced == null) rule,
      for (final other in _siteRules)
        if (other == replaced) rule else if (other.site != rule.site) other,
    ]);
  }

  Future<void> removeSiteRule(SiteRule rule) => _updateSiteRules([
    for (final other in _siteRules)
      if (other != rule) other,
  ]);

  Future<void> _updateSiteRules(List<SiteRule> rules) async {
    // 没有实际变化就不重载内核, 免得断一下.
    if (jsonEncode(rules) == jsonEncode(_siteRules)) return;
    _siteRules = rules;
    notifyListeners();
    await _prefs.setString(_siteRulesKey, jsonEncode(rules));
    await _saveLaunchConfig();
    if (_status == VpnStatus.started) await connect();
  }

  Future<void> setBlockAds(bool value) async {
    _blockAds = value;
    notifyListeners();
    await _prefs.setBool(_blockAdsKey, value);
    await _saveLaunchConfig();
    if (_status == VpnStatus.started) await connect();
  }

  Future<void> setConnectOnBoot(bool value) async {
    _connectOnBoot = value;
    notifyListeners();
    await _prefs.setBool(_connectOnBootKey, value);
    await _system.setConnectOnBoot(value);
  }

  Future<void> setConnectOnLaunch(bool value) {
    _connectOnLaunch = value;
    notifyListeners();
    return _prefs.setBool(_connectOnLaunchKey, value);
  }

  Future<void> setHiddenFromRecents(bool value) async {
    _hiddenFromRecents = value;
    notifyListeners();
    await _prefs.setBool(_hiddenFromRecentsKey, value);
    await _system.setHiddenFromRecents(value);
  }

  Future<TileResult> addTile() => _system.addTile();

  Future<void> setAppearance(Appearance appearance) {
    _appearance.value = appearance;
    return _prefs.setString(_appearanceKey, appearance.name);
  }

  Future<void> select(String tag) async {
    _selected = tag;
    notifyListeners();
    await _prefs.setString(_selectedKey, tag);
    await _saveLaunchConfig();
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

  Future<void> removeNode(String id) => _updateNodes([
    for (final node in _nodes)
      if (node.id != id) node,
  ]);

  /// 返回跳过的链接数. 地址已添加过时等于刷新一次.
  /// 下载失败抛 SubscriptionException, 内容有误抛 FormatException, 都不会改动现有节点.
  Future<int> addSubscription(Uri url) async {
    final existing = _subscriptions.where((s) => s.url == url).firstOrNull;
    if (existing != null) return refreshSubscription(existing);

    final (:nodes, :skipped) = parseSubscription(await fetchSubscription(url));
    final subscription = Subscription.create(url);
    await _saveSubscriptions([..._subscriptions, subscription]);
    await _replaceNodes(subscription.id, nodes);
    return skipped;
  }

  /// 返回跳过的链接数, 只替换这个订阅下的节点.
  Future<int> refreshSubscription(Subscription subscription) async {
    _refreshing.add(subscription.id);
    notifyListeners();
    try {
      final (:nodes, :skipped) = parseSubscription(
        await fetchSubscription(subscription.url),
      );
      await _replaceNodes(subscription.id, nodes);
      return skipped;
    } finally {
      _refreshing.remove(subscription.id);
      notifyListeners();
    }
  }

  Future<void> removeSubscription(String id) async {
    await _saveSubscriptions([
      for (final subscription in _subscriptions)
        if (subscription.id != id) subscription,
    ]);
    await _updateNodes([
      for (final node in _nodes)
        if (node.subscriptionId != id) node,
    ]);
  }

  /// 内核启动失败时抛 PlatformException.
  Future<void> testDelays() async {
    _testing = true;
    _delays.clear();
    notifyListeners();
    final revision = _testRevision;
    try {
      await _withKernel(() async {
        await Future.wait([
          for (final node in _nodes)
            _api.delay(node.id).then((delay) {
              if (revision != _testRevision) return;
              _delays[node.id] = delay;
              notifyListeners();
            }),
        ]);
      });
    } catch (_) {
      // 测到一半换了内核或节点, 失败是意料之中的.
      if (revision == _testRevision) rethrow;
    } finally {
      _testing = false;
      notifyListeners();
    }
  }

  /// 内核启动失败时抛 PlatformException.
  Future<void> testExits() async {
    _testingExits = true;
    _exits.clear();
    notifyListeners();
    final revision = _testRevision;
    try {
      await _withKernel(
        () => Future.wait([
          for (final node in _nodes)
            fetchExitIp(
              proxyPort: exitProxyPort,
              user: node.id,
              password: _api.secret,
            ).then((exit) {
              // 测到一半换了内核或节点, 失败不是节点的问题.
              if (revision != _testRevision) return;
              _exits[node.id] = exit;
              notifyListeners();
            }),
        ]),
      );
    } catch (_) {
      if (revision == _testRevision) rethrow;
    } finally {
      _testingExits = false;
      notifyListeners();
    }
  }

  /// 已连接时直接用 VPN 的内核, 否则临时启动一个, 同时进行的测试共用, 都测完就关.
  Future<void> _withKernel(Future<void> Function() test) async {
    if (_status == VpnStatus.started) return test();
    if (_testKernelUsers++ == 0) {
      _testKernel = _vpn.startTest(
        jsonEncode(
          buildTestConfig(
            nodes: _nodes,
            clashAddress: _clashAddress,
            clashSecret: _api.secret,
          ),
        ),
      );
    }
    try {
      await _testKernel;
      await test();
    } finally {
      if (--_testKernelUsers == 0) await _vpn.stopTest();
    }
  }

  Future<void> _saveSubscriptions(List<Subscription> subscriptions) {
    _subscriptions = subscriptions;
    return _prefs.setString(_subscriptionsKey, jsonEncode(subscriptions));
  }

  Future<void> _replaceNodes(String subscriptionId, List<Node> fresh) async {
    final old = <Node>[];
    final others = <Node>[];
    for (final node in _nodes) {
      (node.subscriptionId == subscriptionId ? old : others).add(node);
    }
    final adopted = adoptNodes(
      subscriptionId: subscriptionId,
      old: old,
      fresh: fresh,
    );
    // 内容没变就不重载内核, 免得每次刷新都断一下.
    if (jsonEncode(adopted) == jsonEncode(old)) return;
    await _updateNodes([...others, ...adopted]);
  }

  Future<void> _updateNodes(List<Node> nodes) async {
    _nodes = nodes;
    _testRevision++;
    _delays.clear();
    _exits.clear();
    if (_selected != autoTag && !nodes.any((node) => node.id == _selected)) {
      _selected = autoTag;
      await _prefs.setString(_selectedKey, autoTag);
    }
    notifyListeners();
    await _prefs.setString(_nodesKey, jsonEncode(nodes));
    await _saveLaunchConfig();
    if (_status != VpnStatus.started) return;
    // 节点写在内核配置里, 改动后要重载才生效.
    await (nodes.isEmpty ? disconnect() : connect());
  }

  void _onEvent(VpnEvent event) {
    switch (event) {
      case VpnStatus status:
        unawaited(_onStatus(status));
      case AutoSelection(:final id):
        _autoPick = id;
        notifyListeners();
    }
  }

  Future<void> _onStatus(VpnStatus status) async {
    _status = status;
    if (!_statusKnown.isCompleted) _statusKnown.complete();
    final revision = ++_statusRevision;
    _testRevision++;
    if (status != VpnStatus.started) {
      unawaited(_trafficSubscription?.cancel());
      _trafficSubscription = null;
      _trafficHistory = const [];
      _autoPick = null;
    }
    // 重载只经过 starting, 总流量接着算.
    if (status == VpnStatus.stopped) _trafficTotal = _noTraffic;
    notifyListeners();
    if (status != VpnStatus.started) return;

    // 启动途中改的模式和节点没赶上这次的配置, 在这里补上.
    await _api.setMode(_mode.clashName);
    await _api.select(proxyTag, _selected);
    // 控制中心开关可能早就连上了, 打开 App 前的流量要问内核.
    final total = await _api.trafficTotal();
    if (revision != _statusRevision) return;
    _addTraffic(total);
    _trafficSubscription = _api.traffic().listen((traffic) {
      final overflow = _trafficHistory.length + 1 - trafficHistoryLength;
      _trafficHistory = [..._trafficHistory.skip(max(0, overflow)), traffic];
      _addTraffic(traffic);
      notifyListeners();
    });
    notifyListeners();
  }

  void _addTraffic(Traffic traffic) => _trafficTotal = (
    up: _trafficTotal.up + traffic.up,
    down: _trafficTotal.down + traffic.down,
  );

  @override
  void dispose() {
    _statusSubscription.cancel();
    _trafficSubscription?.cancel();
    _api.close();
    _appearance.dispose();
    super.dispose();
  }
}
