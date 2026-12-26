// 只备份用户可迁移的配置。不要直接导出偏好存储或内核启动文件，里面有本机控制密钥。
import 'dart:convert';

import 'appearance.dart';
import 'node.dart';
import 'node_parser.dart';
import 'singbox_config.dart';
import 'site_rule.dart';
import 'subscription.dart';

class Backup {
  static const _version = 1;

  const Backup({
    required this.nodes,
    required this.subscriptions,
    required this.selected,
    required this.mode,
    required this.appScope,
    required this.scopedApps,
    required this.siteRules,
    required this.blockAds,
    required this.appearance,
    required this.connectOnBoot,
    required this.connectOnLaunch,
    required this.hiddenFromRecents,
  });

  final List<Node> nodes;
  final List<Subscription> subscriptions;
  final String selected;
  final RouteMode mode;
  final AppScope appScope;
  final Set<String> scopedApps;
  final List<SiteRule> siteRules;
  final bool blockAds;
  final Appearance appearance;
  final bool connectOnBoot;
  final bool connectOnLaunch;
  final bool hiddenFromRecents;

  Map<String, Object> toJson() => {
    'format': 'kite-backup',
    'version': _version,
    'nodes': nodes,
    'subscriptions': subscriptions,
    'selected': selected,
    'mode': mode.name,
    'appScope': appScope.name,
    'scopedApps': scopedApps.toList(),
    'siteRules': siteRules,
    'blockAds': blockAds,
    'appearance': appearance.name,
    'connectOnBoot': connectOnBoot,
    'connectOnLaunch': connectOnLaunch,
    'hiddenFromRecents': hiddenFromRecents,
  };

  factory Backup.decode(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw const FormatException('备份不是有效的 JSON 文件');
    }
    if (data is! Map<String, dynamic> || data['format'] != 'kite-backup') {
      throw const FormatException('请选择 Kite 导出的备份文件');
    }
    final version = _field<int>(data, 'version');
    if (version > _version) throw const FormatException('备份版本较新，请先更新 Kite');
    if (version != _version) throw const FormatException('备份版本无效');

    final sources = <Subscription>[];
    final ids = <String>{};
    for (final row in _field<List>(data, 'subscriptions')) {
      final id = _id(row);
      final url = parseSubscriptionUrl(_field<String>(row, 'url'));
      if (url == null || !validSubscriptionPort(url)) {
        throw const FormatException('备份中的订阅地址无效');
      }
      // 旧版可能同时导入过相同地址，节点归属取决于订阅 ID。
      if (!ids.add(id)) {
        throw const FormatException('备份中有重复的订阅标识');
      }
      sources.add(Subscription(id: id, url: url));
    }

    final nodes = <Node>[];
    final nodeIds = <String>{};
    for (final row in _field<List>(data, 'nodes')) {
      final id = _id(row);
      if (!nodeIds.add(id) ||
          const {autoTag, proxyTag, directTag}.contains(id)) {
        throw const FormatException('备份中的节点标识重复或与内核冲突');
      }
      final name = _field<String>(row, 'name');
      if (name.trim().isEmpty) throw const FormatException('备份中有未命名的节点');
      final source = row['subscription'];
      if (source != null && !ids.contains(source)) {
        throw const FormatException('备份中缺少节点对应的订阅');
      }
      try {
        nodes.add(
          Node(
            id: id,
            name: name,
            subscriptionId: source as String?,
            outbound: checkedOutbound(row['outbound']),
          ),
        );
      } on FormatException catch (error) {
        throw FormatException('第 ${nodes.length + 1} 个节点有误：${error.message}');
      }
    }

    final rules = <SiteRule>[];
    final sites = <String>{};
    for (final row in _field<List>(data, 'siteRules')) {
      final site = parseSite(_field<String>(row, 'site'));
      if (!sites.add(site)) throw const FormatException('备份中有重复规则');
      rules.add(SiteRule(site: site, direct: _field<bool>(row, 'direct')));
    }
    final apps = <String>{};
    for (final item in _field<List>(data, 'scopedApps')) {
      if (item is! String || !_package.hasMatch(item) || !apps.add(item)) {
        throw const FormatException('备份中的分应用名单有误');
      }
    }
    final selected = _field<String>(data, 'selected');
    return Backup(
      nodes: List.unmodifiable(nodes),
      subscriptions: List.unmodifiable(sources),
      selected: nodeIds.contains(selected) ? selected : autoTag,
      mode: _option(data, 'mode', RouteMode.values),
      appScope: _option(data, 'appScope', AppScope.values),
      scopedApps: Set.unmodifiable(apps),
      siteRules: List.unmodifiable(rules),
      blockAds: _field<bool>(data, 'blockAds'),
      appearance: _option(data, 'appearance', Appearance.values),
      connectOnBoot: _field<bool>(data, 'connectOnBoot'),
      connectOnLaunch: _field<bool>(data, 'connectOnLaunch'),
      hiddenFromRecents: _field<bool>(data, 'hiddenFromRecents'),
    );
  }
}

final _package = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*$');
final _identifier = RegExp(r'^[A-Za-z0-9_-]+$');

String _id(Object? row) {
  final value = _field<String>(row, 'id');
  if (!_identifier.hasMatch(value)) throw const FormatException('备份中的标识无效');
  return value;
}

T _field<T>(Object? row, String key) {
  if (row is Map<String, dynamic> && row[key] is T) return row[key] as T;
  throw FormatException('备份字段 $key 缺失或格式有误');
}

T _option<T extends Enum>(
  Map<String, dynamic> data,
  String key,
  List<T> options,
) {
  final name = _field<String>(data, key);
  return options.where((item) => item.name == name).firstOrNull ??
      (throw FormatException('备份中的 $key 选项无效'));
}
