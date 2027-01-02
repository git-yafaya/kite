// 把状态里的数据转成界面文字.
import '../config/node.dart';
import '../config/singbox_config.dart';
import '../state/app_state.dart';

/// 流量实际经过的节点, 选 "自动" 且内核还没给出结果 (或选中节点已不存在) 时为 null.
Node? activeNode(AppState state) => state.selected == autoTag
    ? state.autoPick
    : state.nodeById(state.selected);

/// 已测延迟中耗时最低的可用节点; 尚未测过或全部超时时为 null.
Node? fastestTestedNode(AppState state) {
  Node? best;
  int? bestDelay;
  for (final node in state.nodes) {
    final delay = state.delays[node.id];
    if (delay != null && (bestDelay == null || delay < bestDelay)) {
      best = node;
      bestDelay = delay;
    }
  }
  return best;
}

/// 当前用于展示延迟的节点 ID:
/// 手选时取该节点; 自动模式已连接时只取内核 autoPick, 未连接时取最快实测节点 (若全部超时则取首节点以显示超时).
String? effectiveDelayNodeId(AppState state) {
  if (state.selected != autoTag) return activeNode(state)?.id;
  if (state.autoPick case final pick?) return pick.id;
  if (state.status == VpnStatus.started) return null;
  if (fastestTestedNode(state) case final fastest?) return fastest.id;
  if (state.nodes.isNotEmpty &&
      state.nodes.every((node) => delayTimedOut(state, node.id))) {
    return state.nodes.first.id;
  }
  return null;
}

String selectedName(AppState state) {
  if (state.selected != autoTag) return activeNode(state)?.name ?? '自动';
  final pick = state.autoPick;
  return pick == null ? '自动' : '自动 · ${pick.name}';
}

String selectedProtocolLabel(AppState state) {
  if (state.selected == autoTag) {
    if (state.autoPick case final pick?) {
      return '自动择优 · ${protocolName(pick)}';
    }
    if (state.status != VpnStatus.started) {
      if (fastestTestedNode(state) case final fastest?) {
        return '自动择优 · 候选 ${fastest.name}';
      }
    }
    return '自动择优';
  }
  final node = activeNode(state);
  return node == null ? '自动择优' : protocolName(node);
}

String routeModeSummary(RouteMode mode, {required bool connected}) =>
    switch ((mode, connected)) {
      (RouteMode.rule, false) => '规则分流就绪 · 轻触开启守护',
      (RouteMode.global, false) => '全局代理就绪 · 轻触开启守护',
      (RouteMode.direct, false) => '全直连模式就绪 · 轻触开启',
      (RouteMode.rule, true) => '规则分流守护中 · 国内直连不绕路',
      (RouteMode.global, true) => '全局代理守护中 · 全部流量经节点',
      (RouteMode.direct, true) => '全直连运行中 · 不经过代理节点',
    };

String protocolName(Node node) => switch (node.outbound['type']) {
  'hysteria2' => 'Hysteria2',
  'vless' => 'VLESS',
  final type => '$type',
};

/// 没测过时返回 null.
String? delayLabel(AppState state, String? id) {
  if (id == null || !state.delays.containsKey(id)) return null;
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
    id != null && state.delays.containsKey(id) && state.delays[id] == null;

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
