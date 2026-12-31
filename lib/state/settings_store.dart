// 设置在本机偏好里的读写.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/appearance.dart';
import '../config/settings.dart';
import '../config/singbox_config.dart';
import '../config/site_rule.dart';

Settings loadSettings(SharedPreferences prefs) {
  T option<T extends Enum>(String key, List<T> values) =>
      values.byName(prefs.getString(key) ?? values.first.name);
  bool flag(String key) => prefs.getBool(key) ?? false;
  return Settings(
    mode: option('mode', RouteMode.values),
    appScope: option('app_scope', AppScope.values),
    scopedApps: {...?prefs.getStringList('scoped_apps')},
    siteRules: [
      for (final json
          in jsonDecode(prefs.getString('site_rules') ?? '[]') as List)
        SiteRule.fromJson(json as Map<String, dynamic>),
    ],
    blockAds: flag('block_ads'),
    appearance: option('appearance', Appearance.values),
    connectOnBoot: flag('connect_on_boot'),
    connectOnLaunch: flag('connect_on_launch'),
    hiddenFromRecents: flag('hidden_from_recents'),
  );
}

Future<void> saveSettings(SharedPreferences prefs, Settings settings) =>
    Future.wait([
      prefs.setString('mode', settings.mode.name),
      prefs.setString('app_scope', settings.appScope.name),
      prefs.setStringList('scoped_apps', [...settings.scopedApps]),
      prefs.setString('site_rules', jsonEncode(settings.siteRules)),
      prefs.setBool('block_ads', settings.blockAds),
      prefs.setString('appearance', settings.appearance.name),
      prefs.setBool('connect_on_boot', settings.connectOnBoot),
      prefs.setBool('connect_on_launch', settings.connectOnLaunch),
      prefs.setBool('hidden_from_recents', settings.hiddenFromRecents),
    ]);
