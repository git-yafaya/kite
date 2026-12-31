// 用户设置: 存进本机偏好, 也随备份导出.
import 'appearance.dart';
import 'singbox_config.dart';
import 'site_rule.dart';

class Settings {
  const Settings({
    this.mode = RouteMode.rule,
    this.appScope = AppScope.all,
    this.scopedApps = const {},
    this.siteRules = const [],
    this.blockAds = false,
    this.appearance = Appearance.system,
    this.connectOnBoot = false,
    this.connectOnLaunch = false,
    this.hiddenFromRecents = false,
  });

  final RouteMode mode;
  final AppScope appScope;

  /// [appScope] 针对的应用包名.
  final Set<String> scopedApps;

  /// 自己指定的规则, 新加的在前.
  final List<SiteRule> siteRules;

  /// 是否拦截广告, 只在规则模式下生效.
  final bool blockAds;
  final Appearance appearance;
  final bool connectOnBoot;
  final bool connectOnLaunch;
  final bool hiddenFromRecents;

  Settings copyWith({
    RouteMode? mode,
    AppScope? appScope,
    Set<String>? scopedApps,
    List<SiteRule>? siteRules,
    bool? blockAds,
    Appearance? appearance,
    bool? connectOnBoot,
    bool? connectOnLaunch,
    bool? hiddenFromRecents,
  }) => Settings(
    mode: mode ?? this.mode,
    appScope: appScope ?? this.appScope,
    scopedApps: scopedApps ?? this.scopedApps,
    siteRules: siteRules ?? this.siteRules,
    blockAds: blockAds ?? this.blockAds,
    appearance: appearance ?? this.appearance,
    connectOnBoot: connectOnBoot ?? this.connectOnBoot,
    connectOnLaunch: connectOnLaunch ?? this.connectOnLaunch,
    hiddenFromRecents: hiddenFromRecents ?? this.hiddenFromRecents,
  );
}
