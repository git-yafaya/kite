// App 状态: 持久化节点和设置, 协调 VPN 启停与 clash_api. 界面只和这里打交道.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/appearance.dart';
import '../config/backup.dart';
import '../config/config_error.dart';
import '../config/domestic_apps.dart';
import '../config/node.dart';
import '../config/node_parser.dart';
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
import 'daily.dart';
import 'flow_log.dart';
import 'node_store.dart';
import 'node_tests.dart';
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
export 'node_store.dart' show ConfigNotApplied, SubscriptionCancelled;

/// 网速曲线保留的点数, 内核每秒推送一次.
const trafficHistoryLength = 60;

const _clashAddress = '127.0.0.1:9797';
const _modeKey = 'mode';
const _appScopeKey = 'app_scope';
const _scopedAppsKey = 'scoped_apps';
const _siteRulesKey = 'site_rules';
const _blockAdsKey = 'block_ads';
const _domesticExcludedKey = 'domestic_apps_excluded';
const _appearanceKey = 'appearance';
const _connectOnBootKey = 'connect_on_boot';
const _connectOnLaunchKey = 'connect_on_launch';
const _hiddenFromRecentsKey = 'hidden_from_recents';
const _secretKey = 'clash_secret';
const _releaseKey = 'latest_release';
const _releaseCheckedKey = 'release_checked_at';

const Traffic _noTraffic = (up: 0, down: 0);

class AppState extends ChangeNotifier {
  AppState._(this._prefs, this._vpn, this._api)
    : _mode = RouteMode.values.byName(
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
    // 清空应用数据会删掉偏好，但系统可能仍启用开机接收器。缺省的关闭也要同步。
    await state._system.setConnectOnBoot(state._connectOnBoot);
    if (state._hiddenFromRecents) {
      await state._system.setHiddenFromRecents(true);
    }
    // 一天内不重复检查，重开后沿用上次的结果。已经升级过则不再提示。
    if (prefs.getString(_releaseKey) case final body?) {
      state._availableUpdate = parseRelease(body, (await state.versions).app);
    }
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
  RouteMode _mode;
  final _installedApps = InstalledApps();
  final _system = SystemChannel();
  final _backupFiles = BackupChannel();
  AppScope _appScope;
  Set<String> _scopedApps;
  List<SiteRule> _siteRules;
  bool _blockAds;
  bool _connectOnBoot;
  bool _connectOnLaunch;
  bool _hiddenFromRecents;
  final ValueNotifier<Appearance> _appearance;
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
  RouteMode get mode => _mode;
  VpnStatus get status => _controller.status;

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

  AppRelease? _availableUpdate;
  AppRelease? get availableUpdate => _availableUpdate;

  Future<void> checkForUpdate() async {
    final (:body, :release) = await checkRelease((await versions).app);
    _availableUpdate = release;
    notifyListeners();
    await _prefs.setString(_releaseKey, body);
    await _prefs.setInt(
      _releaseCheckedKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  bool _refreshingDaily = false;

  /// 打开或回到 Kite 时调用: 每天检查一次新版, 刷新一次订阅.
  Future<void> refreshDaily() async {
    if (_refreshingDaily) return;
    _refreshingDaily = true;
    try {
      await Future.wait([
        _store.refreshDue(),
        if (dueDaily(_prefs.getInt(_releaseCheckedKey))) _checkQuietly(),
      ]);
    } finally {
      _refreshingDaily = false;
    }
  }

  Future<void> _checkQuietly() async {
    try {
      await checkForUpdate();
    } on UpdateException {
      // 用户没有主动操作，不打扰，下次打开再试。手动检查会显示原因。
    }
  }

  /// 随包附带的历次更新公告 (Markdown).
  late final Future<String> notice = rootBundle.loadString('NOTICE.md');

  /// 安装包的下载百分比, 没在更新时为 null.
  final _updateProgress = ValueNotifier<int?>(null);
  ValueListenable<int?> get updateProgress => _updateProgress;

  /// 下载 [availableUpdate] 并打开系统的安装界面.
  Future<void> installUpdate() async {
    _updateProgress.value = 0;
    try {
      final apk = await downloadRelease(
        _availableUpdate!,
        (percent) => _updateProgress.value = percent,
      );
      await _foreground();
      // 下载可能要走代理，所以下完才断开。连着 VPN 覆盖安装，网络可能无法恢复。
      if (status == VpnStatus.started) await disconnect();
      await _system.installApk(apk.path);
    } finally {
      _updateProgress.value = null;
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

  /// 网速只通知流量卡片，节点列表和设置页不用跟着重建。
  ValueListenable<({List<Traffic> history, Traffic total})> get traffic =>
      _traffic;

  bool get testing => _tests.testing;

  /// 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, int?> get delays => _tests.delays;
  bool get testingExits => _tests.testingExits;

  /// 各节点的出口 IP. 没测过的节点不在表里, 值为 null 表示测试失败.
  Map<String, ExitIp?> get exits => _tests.exits;

  /// 选中 "自动" 时内核实际使用的节点.
  Node? get autoPick => nodes.where((node) => node.id == _autoPick).firstOrNull;

  Future<void> connect() => _controller.apply(VpnChange.connect);

  /// 界面显示后调用一次, 按设置自动连接. 不连接时也重新保存启动配置,
  /// 升级后磁贴和开机连接才会用上新版的配置.
  Future<void> launched() async {
    await _controller.statusKnown;
    await _excludeDomesticApps();
    if (nodes.isEmpty) return;
    final connecting = _connectOnLaunch && status == VpnStatus.stopped;
    await _controller.apply(connecting ? VpnChange.connect : VpnChange.save);
  }

  /// 只做一次, 之后名单由用户决定. "仅选中" 本来就只有挑过的应用经过 VPN.
  Future<void> _excludeDomesticApps() async {
    if (_prefs.getBool(_domesticExcludedKey) ?? false) return;
    if (_appScope != AppScope.include) {
      final domestic = {
        for (final app in await installedApps())
          if (isDomesticApp(app.package)) app.package,
      };
      if (domestic.isNotEmpty) {
        // "全部" 下留着的名单可能是以前 "仅选中" 用的, 不能当成要排除的.
        final excluded = _appScope == AppScope.exclude
            ? _scopedApps
            : const <String>{};
        _appScope = AppScope.exclude;
        _scopedApps = {...excluded, ...domestic};
        notifyListeners();
        await _prefs.setString(_appScopeKey, _appScope.name);
        await _prefs.setStringList(_scopedAppsKey, [..._scopedApps]);
      }
    }
    await _prefs.setBool(_domesticExcludedKey, true);
  }

  Map<String, dynamic> _config(List<Node> candidates, {Backup? backup}) =>
      buildConfig(
        nodes: candidates,
        selected:
            backup?.selected ??
            (candidates.any((n) => n.id == selected) ? selected : autoTag),
        mode: backup?.mode ?? _mode,
        clashAddress: _clashAddress,
        clashSecret: _api.secret,
        appScope: backup?.appScope ?? _appScope,
        scopedApps: backup?.scopedApps ?? _scopedApps,
        siteRules: backup?.siteRules ?? _siteRules,
        blockAds: backup?.blockAds ?? _blockAds,
      );

  Future<void> _checkNodes(List<Node> candidates, {Backup? backup}) async {
    for (final node in candidates) {
      try {
        checkNodeFields(node.outbound);
      } on FormatException catch (error) {
        throw FormatException('节点「${node.name}」：${error.message}');
      }
    }
    final config = _config(candidates, backup: backup);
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
    await _store.ensureApplicable();
    if (nodes.isEmpty) return null;
    return (
      json: jsonEncode(_config(nodes)),
      names: {for (final node in nodes) node.id: node.name},
      mode: _mode,
      selected: selected,
    );
  }

  Future<void> disconnect() => _vpn.stop();

  Future<bool> exportBackup() async {
    await _store.ensureApplicable();
    return _backupFiles.save(
      jsonEncode(
        Backup(
          nodes: nodes,
          subscriptions: subscriptions,
          selected: selected,
          mode: _mode,
          appScope: _appScope,
          scopedApps: _scopedApps,
          siteRules: _siteRules,
          blockAds: _blockAds,
          appearance: _appearance.value,
          connectOnBoot: _connectOnBoot,
          connectOnLaunch: _connectOnLaunch,
          hiddenFromRecents: _hiddenFromRecents,
        ),
      ),
    );
  }

  /// 预览只读取数据，用户确认后才调用 restoreBackup。
  Future<Backup?> pickBackup() async {
    final text = await _backupFiles.pick();
    return text == null ? null : Backup.decode(text);
  }

  Future<void> restoreBackup(Backup backup) async {
    if (backup.nodes.isNotEmpty) {
      try {
        await _checkNodes(backup.nodes, backup: backup);
      } on FormatException catch (error) {
        throw ConfigNotApplied(error.message);
      }
    }
    await _store.restore(backup, () async {
      // 不逐个调用设置方法，以免提前通知界面或用半份配置重载。
      await Future.wait([
        _system.setConnectOnBoot(backup.connectOnBoot),
        _system.setHiddenFromRecents(backup.hiddenFromRecents),
      ]);
      await Future.wait([
        _prefs.setString(_modeKey, backup.mode.name),
        _prefs.setString(_appScopeKey, backup.appScope.name),
        _prefs.setStringList(_scopedAppsKey, backup.scopedApps.toList()),
        _prefs.setString(_siteRulesKey, jsonEncode(backup.siteRules)),
        _prefs.setBool(_blockAdsKey, backup.blockAds),
        _prefs.setString(_appearanceKey, backup.appearance.name),
        _prefs.setBool(_connectOnBootKey, backup.connectOnBoot),
        _prefs.setBool(_connectOnLaunchKey, backup.connectOnLaunch),
        _prefs.setBool(_hiddenFromRecentsKey, backup.hiddenFromRecents),
      ]);
      _mode = backup.mode;
      _appScope = backup.appScope;
      _scopedApps = backup.scopedApps;
      _siteRules = backup.siteRules;
      _blockAds = backup.blockAds;
      _connectOnBoot = backup.connectOnBoot;
      _connectOnLaunch = backup.connectOnLaunch;
      _hiddenFromRecents = backup.hiddenFromRecents;
      _appearance.value = backup.appearance;
      _autoPick = null;
    });
  }

  /// 实时日志, 只有连接后才能读.
  Stream<LogEntry> logs() => _api.logs();

  /// 从订阅时起的流量去向, 每秒更新, 只有连接后才能读.
  Stream<List<SiteFlow>> flows() {
    final log = FlowLog();
    return _vpn.flows().map(log.update);
  }

  Future<void> setMode(RouteMode mode) async {
    _mode = mode;
    notifyListeners();
    await _prefs.setString(_modeKey, mode.name);
    await _controller.apply(VpnChange.mode);
  }

  Future<List<InstalledApp>> installedApps() => _installedApps.list();

  Future<Uint8List> appIcon(String package) => _installedApps.icon(package);

  Future<void> setAppScope(AppScope scope, Set<String> apps) async {
    final sameApps = setEquals(apps, _scopedApps);
    if (scope == _appScope && sameApps) return;
    // 一直是 "全部" 时名单不起作用, 不用重载内核.
    final reload = scope != _appScope || scope != AppScope.all;
    _appScope = scope;
    _scopedApps = apps;
    notifyListeners();
    await _prefs.setString(_appScopeKey, scope.name);
    await _prefs.setStringList(_scopedAppsKey, [...apps]);
    if (reload) await _controller.apply(VpnChange.reload);
  }

  /// [old] 是正在编辑的那条, 新规则留在它的位置. 同一网址只留一条.
  Future<void> saveSiteRule(SiteRule rule, {SiteRule? old}) {
    final replaced = old ?? _siteRules.where(rule.sameSite).firstOrNull;
    return _updateSiteRules([
      if (replaced == null) rule,
      for (final other in _siteRules)
        if (other == replaced) rule else if (!rule.sameSite(other)) other,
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
    await _controller.apply(VpnChange.reload);
  }

  Future<void> setBlockAds(bool value) async {
    _blockAds = value;
    notifyListeners();
    await _prefs.setBool(_blockAdsKey, value);
    await _controller.apply(VpnChange.reload);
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
    await _store.ensureApplicable();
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
        _autoPick = id;
        notifyListeners();
      case TrafficSample(:final speed, :final total):
        if (status != VpnStatus.started) return;
        final history = _traffic.value.history;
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
    _traffic.dispose();
    _updateProgress.dispose();
    _api.close();
    _appearance.dispose();
    super.dispose();
  }
}
