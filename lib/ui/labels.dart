// 把状态里的数据转成界面文字.
import '../config/node.dart';
import '../config/singbox_config.dart';
import '../state/app_state.dart';

/// 流量实际经过的节点, 选 "自动" 且内核还没给出结果时为 null.
Node? activeNode(AppState state) => state.selected == autoTag
    ? state.autoPick
    : state.nodes.firstWhere((node) => node.id == state.selected);

String selectedName(AppState state) {
  final node = activeNode(state);
  if (state.selected != autoTag) return node!.name;
  return node == null ? '自动' : '自动 · ${node.name}';
}

String protocolName(Node node) => switch (node.outbound['type']) {
  'hysteria2' => 'Hysteria2',
  'vless' => 'VLESS',
  final type => '$type',
};

/// 没测过时返回 null.
String? delayLabel(AppState state, String? id) {
  if (!state.delays.containsKey(id)) return null;
  final delay = state.delays[id];
  return delay == null ? '超时' : '$delay ms';
}

/// 没测过时返回 null.
String? exitLabel(AppState state, String id) {
  if (!state.exits.containsKey(id)) return null;
  final exit = state.exits[id];
  return exit == null ? '出口测试失败' : '${exit.country} ${exit.ip}';
}

String appScopeLabel(AppState state) => switch (state.appScope) {
  AppScope.all => '全部应用',
  AppScope.include => '仅 ${state.scopedApps.length} 个',
  AppScope.exclude => '排除 ${state.scopedApps.length} 个',
};

bool delayTimedOut(AppState state, String? id) =>
    state.delays.containsKey(id) && state.delays[id] == null;

String directReasonLabel(DirectReason reason) => switch (reason) {
  DirectReason.mode => '直连模式',
  DirectReason.siteRule => '规则',
  DirectReason.lan => '局域网',
  DirectReason.china => '国内',
};

String formatSpeed(int bytes) => '${formatBytes(bytes)}/s';

/// 按 1024 进位.
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${unit == 0 ? bytes : value.toStringAsFixed(1)} ${units[unit]}';
}
