// App 状态: 持久化节点和设置, 协调 VPN 启停与 clash_api. 界面只和这里打交道.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appearance.dart';
import '../config/backup.dart';
import '../config/config_error.dart';
import '../config/domestic_apps.dart';
import '../config/node.dart';
import '../config/node_parser.dart';
import '../config/settings.dart';
import '../config/singbox_config.dart';
import '../config/site_rule.dart';
import '../config/subscription.dart';
import '../core/backup_channel.dart';
import '../core/clash_api.dart';
import '../core/exit_ip.dart';
import '../core/installed_apps.dart';
import '../core/release_client.dart';
import '../core/system_channel.dart';
import '../core/vpn_channel.dart';
import 'flow_log.dart';
import 'node_store.dart';
import 'node_tests.dart';
import 'settings_store.dart';
import 'updates.dart';
import 'vpn_controller.dart';

export '../config/appearance.dart' show Appearance;
export '../config/backup.dart' show Backup;
export '../core/clash_api.dart' show LogEntry, LogLevel;
export '../core/exit_ip.dart' show ExitIp;
export '../core/installed_apps.dart' show InstalledApp;
export '../core/release_client.dart' show AppRelease, UpdateException;
export '../core/subscription_client.dart' show SubscriptionException;
export '../core/system_channel.dart' show TileResult;
export '../core/vpn_channel.dart' show Traffic, VpnStatus;
export 'flow_log.dart' show DirectReason, SiteFlow;
export 'node_store.dart' show SubscriptionCancelled;

/// 网速曲线保留的点数, 内核每秒推送一次.
const trafficHistoryLength = 60;

const _clashAddress = '127.0.0.1:9797';
const _domesticExcludedKey = 'domestic_apps_excluded';
const _secretKey = 'clash_secret';

const Traffic _noTraffic = (up: 0, down: 0);

class AppState extends ChangeNotifier {
  AppState._(this._prefs, this._vpn, this._api)
    : _settings = loadSettings(_prefs) {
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
    // 清空应用数据会删掉偏好，但系统可能仍启用开机接收器。缺省的关闭也要同步。
    await Future.wait([
      state._system.setConnectOnBoot(state.connectOnBoot),
      if (state.hiddenFromRecents) state._system.setHiddenFromRecents(true),
      state._updates.restore(),
    ]);
    return state;
  }

  final SharedPreferences _prefs;
  final VpnChannel _vpn;
  final ClashApi _api;
  late final StreamSubscription<VpnEvent> _statusSubscription;

  late final _store = NodeStore(_prefs, _checkNodes, notifyListeners, () {
    _tests.invalidate(nodesChanged: true);
    notifyListeners();
    return _controller.apply(VpnChange.reload);
  });
  final _installedApps = InstalledApps();
  final _system = SystemChannel();
  final _backupFiles = BackupChannel();
  late final _updates = Updates(
    _prefs,
    () async => (await versions).app,
    notifyListeners,
  );
  Settings _settings;
  late final _controller = VpnController(_vpn, _api, _launchConfig);

  late final _tests = NodeTests(_api, _vpn, notifyListeners, _prepareTest);
  final _traffic = ValueNotifier<({List<Traffic> history, Traffic total})>((
    history: const [],
    total: _noTraffic,
  ));
  String? _autoPick;

  List<Node> get nodes => _store.nodes;
  List<Subscription> get subscriptions => _store.subscriptions;

  /// 正在刷新的订阅 id.
  Set<String> get refreshing => _store.refreshing;

  /// 选中的节点 id, 或 [autoTag].
  String get selected => _store.selected;
  VpnStatus get status => _controller.status;

  RouteMode get mode => _settings.mode;
  AppScope get appScope => _settings.appScope;
  Set<String> get scopedApps => _settings.scopedApps;
  List<SiteRule> get siteRules => _settings.siteRules;
  bool get blockAds => _settings.blockAds;
  bool get connectOnBoot => _settings.connectOnBoot;
  bool get connectOnLaunch => _settings.connectOnLaunch;
  bool get hiddenFromRecents => _settings.hiddenFromRecents;

  /// 单独通知, 免得测延迟等更新连带重建整个 App.
  ValueListenable<Appearance> get appearance => _appearance;
  late final _appearance = ValueNotifier(_settings.appearance);

  /// App 和内核的版本号.
  late final Future<({String app, String core})> versions = _vpn.versions();

  AppRelease? get availableUpdate => _updates.available;
  ValueListenable<int?> get updateProgress => _updates.progress;
  Future<void> checkForUpdate() => _updates.check();

  /// 下载 [availableUpdate] 并打开系统的安装界面.
  Future<void> installUpdate() => _updates.install((apk) async {
    // 下载可能要走代理，所以下完才断开。连着 VPN 覆盖安装，网络可能无法恢复。
    if (status == VpnStatus.started) await disconnect();
    await _system.installApk(apk);
  });

  bool _refreshingDaily = false;

  /// 打开或回到 Kite 时调用: 每天检查一次新版, 刷新一次订阅.
  Future<void> refreshDaily() async {
    if (_refreshingDaily) return;
    _refreshingDaily = true;
    try {
      await Future.wait([_store.refreshDue(), _updates.checkDue()]);
    } finally {
      _refreshingDaily = false;
    }
  }

  /// 随包附带的历次更新公告 (Markdown).
  late final Future<String> notice = rootBundle.loadString('NOTICE.md');

  /// 网速只通知流量卡片，节点列表和设置页不用跟着重建。
  ValueListenable<({List<Traffic> history, Traffic total})> get traffic =>
      _traffic;

  bool get testing => _tests.testing;

  /// 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, int?> get delays => _tests.delays;
  bool get testingExits => _tests.testingExits;

  /// 各节点的出口 IP. 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, ExitIp?> get exits => _tests.exits;

  /// 按节点 id 做 O(1) 查找; [id] 为 null 或不存在时返回 null.
  Node? nodeById(String? id) => _store.byId(id);

  /// 选中 "自动" 时内核实际使用的节点.
  Node? get autoPick => _store.byId(_autoPick);

  Future<void> connect() => _controller.apply(VpnChange.connect);

  /// 界面显示后调用一次, 按设置自动连接. 不连接时也重新保存启动配置,
  /// 升级后磁贴和开机连接才会用上新版的配置.
  Future<void> launched() async {
    await _controller.statusKnown;
    await _excludeDomesticApps();
    if (nodes.isEmpty) return;
    final connecting = connectOnLaunch && status == VpnStatus.stopped;
    await _controller.apply(connecting ? VpnChange.connect : VpnChange.save);
  }

  /// 只做一次, 之后名单由用户决定. "仅选中" 本来就只有挑过的应用经过 VPN.
  Future<void> _excludeDomesticApps() async {
    if (_prefs.getBool(_domesticExcludedKey) ?? false) return;
    if (appScope != AppScope.include) {
      final domestic = {
        for (final app in await installedApps())
          if (isDomesticApp(app.package)) app.package,
      };
      if (domestic.isNotEmpty) {
        // "全部" 下留着的名单可能是以前 "仅选中" 用的, 不能当成要排除的.
        final excluded = appScope == AppScope.exclude
            ? scopedApps
            : const <String>{};
        await _change(
          _settings.copyWith(
            appScope: AppScope.exclude,
            scopedApps: {...excluded, ...domestic},
          ),
        );
      }
    }
    await _prefs.setBool(_domesticExcludedKey, true);
  }

  Map<String, dynamic> _config(
    List<Node> nodes,
    String selected,
    Settings settings, {
    required bool hasSelected,
  }) => buildConfig(
    nodes: nodes,
    selected: hasSelected ? selected : autoTag,
    mode: settings.mode,
    clashAddress: _clashAddress,
    clashSecret: _api.secret,
    appScope: settings.appScope,
    scopedApps: settings.scopedApps,
    siteRules: settings.siteRules,
    blockAds: settings.blockAds,
  );

  /// 恢复 [backup] 时, 连同里面的选择和设置一起检查.
  Future<void> _checkNodes(List<Node> candidates, [Backup? backup]) async {
    final target = backup?.selected ?? selected;
    var hasSelected = false;
    for (final node in candidates) {
      if (node.id == target) hasSelected = true;
      try {
        checkNodeFields(node.outbound);
      } on FormatException catch (error) {
        throw FormatException('节点「${node.name}」：${error.message}');
      }
    }
    final config = _config(
      candidates,
      target,
      backup?.settings ?? _settings,
      hasSelected: hasSelected,
    );
    try {
      await _vpn.checkConfig(jsonEncode(config));
    } on FormatException catch (error) {
      throw FormatException(
        describeConfigError(
          error.message,
          candidates,
          config['outbounds'] as List,
        ),
      );
    }
  }

  Future<LaunchConfig?> _launchConfig() async {
    if (nodes.isEmpty) return null;
    final hasSelected = _store.byId(selected) != null;
    return (
      json: jsonEncode(
        _config(
          nodes,
          selected,
          _settings,
          hasSelected: hasSelected,
        ),
      ),
      names: {for (final node in nodes) node.id: node.name},
      mode: mode,
      selected: hasSelected ? selected : autoTag,
    );
  }

  Future<void> disconnect() => _controller.disconnect();

  Future<bool> exportBackup() => _backupFiles.save(
    jsonEncode(
      Backup(
        nodes: nodes,
        subscriptions: subscriptions,
        selected: selected,
        settings: _settings,
      ),
    ),
  );

  /// 预览只读取数据，用户确认后才调用 restoreBackup。
  Future<Backup?> pickBackup() async {
    final text = await _backupFiles.pick();
    return text == null ? null : Backup.decode(text);
  }

  Future<void> restoreBackup(Backup backup) async {
    if (backup.nodes.isNotEmpty) {
      await _checkNodes(backup.nodes, backup);
    }
    await _store.restore(backup, () async {
      // 节点换好后再一起通知界面。
      await _system.setConnectOnBoot(backup.settings.connectOnBoot);
      await _system.setHiddenFromRecents(backup.settings.hiddenFromRecents);
      await _put(backup.settings);
      _autoPick = null;
    });
  }

  Future<void> _change(Settings settings) {
    final saving = _put(settings);
    notifyListeners();
    return saving;
  }

  Future<void> _put(Settings settings) {
    _settings = settings;
    _appearance.value = settings.appearance;
    return saveSettings(_prefs, settings);
  }

  /// 实时日志, 只有连接后才能读.
  Stream<LogEntry> logs() => _api.logs();

  /// 从订阅时起的流量去向, 每秒更新, 只有连接后才能读.
  Stream<List<SiteFlow>> flows() {
    final log = FlowLog();
    return _vpn.flows().map(log.update);
  }

  Future<void> setMode(RouteMode mode) async {
    await _change(_settings.copyWith(mode: mode));
    await _controller.apply(VpnChange.mode);
  }

  Future<List<InstalledApp>> installedApps() => _installedApps.list();

  Future<Uint8List> appIcon(String package) => _installedApps.icon(package);

  Future<void> setAppScope(AppScope scope, Set<String> apps) async {
    if (scope == appScope && setEquals(apps, scopedApps)) return;
    // 一直是 "全部" 时名单不起作用, 不用重载内核.
    final reload = scope != appScope || scope != AppScope.all;
    await _change(_settings.copyWith(appScope: scope, scopedApps: apps));
    if (reload) await _controller.apply(VpnChange.reload);
  }

  /// [old] 是正在编辑的那条, 新规则留在它的位置. 同一网址只留一条.
  Future<void> saveSiteRule(SiteRule rule, {SiteRule? old}) {
    final replaced = old ?? siteRules.where(rule.sameSite).firstOrNull;
    return _updateSiteRules([
      if (replaced == null) rule,
      for (final other in siteRules)
        if (other == replaced) rule else if (!rule.sameSite(other)) other,
    ]);
  }

  Future<void> removeSiteRule(SiteRule rule) => _updateSiteRules([
    for (final other in siteRules)
      if (other != rule) other,
  ]);

  Future<void> _updateSiteRules(List<SiteRule> rules) async {
    // 没有实际变化就不重载内核, 免得断一下.
    if (_sameSiteRules(rules, siteRules)) return;
    await _change(_settings.copyWith(siteRules: rules));
    await _controller.apply(VpnChange.reload);
  }

  static bool _sameSiteRules(List<SiteRule> a, List<SiteRule> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].site != b[i].site || a[i].direct != b[i].direct) return false;
    }
    return true;
  }

  Future<void> setBlockAds(bool value) async {
    await _change(_settings.copyWith(blockAds: value));
    await _controller.apply(VpnChange.reload);
  }

  Future<void> setConnectOnBoot(bool value) async {
    await _change(_settings.copyWith(connectOnBoot: value));
    await _system.setConnectOnBoot(value);
  }

  Future<void> setConnectOnLaunch(bool value) =>
      _change(_settings.copyWith(connectOnLaunch: value));

  Future<void> setHiddenFromRecents(bool value) async {
    await _change(_settings.copyWith(hiddenFromRecents: value));
    await _system.setHiddenFromRecents(value);
  }

  Future<TileResult> addTile() => _system.addTile();

  Future<void> setAppearance(Appearance appearance) =>
      _change(_settings.copyWith(appearance: appearance));

  Future<void> select(String tag) async {
    await _store.select(tag);
    await _controller.apply(VpnChange.selection);
  }

  Future<void> importText(String text) => _store.importText(text);
  Future<void> saveNode(Node node) => _store.save(node);
  Future<void> removeNode(String id) => _store.remove(id);
  Future<int> addSubscription(Uri url) => _store.addSubscription(url);
  Future<int> refreshSubscription(Subscription source) =>
      _store.refresh(source);
  Future<void> removeSubscription(String id) => _store.removeSubscription(id);

  Future<TestConfig> _prepareTest() async {
    await _controller.statusKnown;
    return (nodes: nodes, connected: status == VpnStatus.started);
  }

  Future<void> testDelays() => _tests.testDelays();
  Future<void> testExits() => _tests.testExits();

  void _onEvent(VpnEvent event) {
    switch (event) {
      case VpnStatus status:
        if (_controller.onStatus(status)) _tests.invalidate();
        if (status != VpnStatus.started) {
          _autoPick = null;
          _traffic.value = (
            history: const [],
            total: status == VpnStatus.stopped
                ? _noTraffic
                : _traffic.value.total,
          );
        }
        notifyListeners();
      case AutoSelection(:final id):
        if (status != VpnStatus.started || _autoPick == id) return;
        _autoPick = id;
        notifyListeners();
      case TrafficSample(:final speed, :final total):
        if (status != VpnStatus.started) return;
        final current = _traffic.value;
        final history = current.history;
        if (speed == _noTraffic &&
            total == current.total &&
            history.length == trafficHistoryLength &&
            history.every((point) => point == _noTraffic)) {
          return;
        }
        final overflow = history.length + 1 - trafficHistoryLength;
        _traffic.value = (
          history: [...history.skip(max(0, overflow)), speed],
          total: total,
        );
    }
  }

  @override
  void dispose() {
    _statusSubscription.cancel();
    _tests.dispose();
    _traffic.dispose();
    _updates.dispose();
    _api.close();
    _appearance.dispose();
    super.dispose();
  }
}
