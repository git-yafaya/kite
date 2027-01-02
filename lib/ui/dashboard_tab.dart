// 首页标签: 连接, 当前节点与一键测延迟, 模式, 网速仪表.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'connect_card.dart';
import 'labels.dart';
import 'messages.dart';
import 'page_header.dart';
import 'page_parts.dart';
import 'selector_card.dart';
import 'soft_card.dart';
import 'speed_card.dart';
import 'theme.dart';

class DashboardTab extends StatelessWidget {
  const DashboardTab({
    super.key,
    required this.state,
    required this.onOpenConfig,
  });

  static const _gap = SizedBox(height: 12);

  final AppState state;
  final VoidCallback onOpenConfig;

  @override
  Widget build(BuildContext context) {
    final started = state.status == VpnStatus.started;
    final subtitle = switch (state.status) {
      VpnStatus.stopped => routeModeSummary(state.mode, connected: false),
      VpnStatus.started => routeModeSummary(state.mode, connected: true),
      VpnStatus.starting => '正在建立安全隧道…',
      VpnStatus.stopping => '正在释放隧道连接…',
    };
    return ListView(
      padding: tabPadding(context),
      children: [
        const PageHeader('Kite'),
        ConnectCard(
          status: state.status,
          subtitle: subtitle,
          onPressed: () => showVpnError(
            ScaffoldMessenger.of(context),
            started ? state.disconnect() : state.connect(),
          ),
        ),
        _gap,
        _NodeCard(state: state, onTap: onOpenConfig),
        _gap,
        SelectorCard(
          icon: Icons.alt_route_rounded,
          label: '模式',
          options: const {
            RouteMode.rule: '规则',
            RouteMode.global: '全局',
            RouteMode.direct: '直连',
          },
          value: state.mode,
          onChanged: (mode) =>
              showVpnError(ScaffoldMessenger.of(context), state.setMode(mode)),
        ),
        _gap,
        // 放在最后, AnimatedSize + 渐变切换消除连接/断开跳变, RepaintBoundary 隔离每秒重绘.
        AnimatedSize(
          duration: motionDuration(context),
          curve: motionCurve,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: motionDuration(context),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: started
                ? RepaintBoundary(
                    key: const ValueKey('speed-active'),
                    child: ValueListenableBuilder(
                      valueListenable: state.traffic,
                      builder: (_, data, _) =>
                          SpeedCard(history: data.history, total: data.total),
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('speed-idle')),
          ),
        ),
      ],
    );
  }
}

/// 当前节点: 点卡片去换节点, 未连接或已连接时均可直接在右侧胶囊一键测延迟.
class _NodeCard extends StatelessWidget {
  const _NodeCard({required this.state, required this.onTap});

  final AppState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canTest =
        state.status == VpnStatus.started || state.status == VpnStatus.stopped;
    return SoftCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHeader(
            icon: Icons.dns_outlined,
            label: '节点',
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      selectedName(state),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      selectedProtocolLabel(state),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (canTest) ...[
                const SizedBox(width: 10),
                _delayButton(context, colors),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _delayButton(BuildContext context, ColorScheme colors) {
    final id = effectiveDelayNodeId(state);
    final tested = id != null && state.delays.containsKey(id);
    final tierColor =
        resolveDelayColor(context, tested: tested, delay: state.delays[id]) ??
        colors.primary;
    final dark = colors.brightness == Brightness.dark;
    final fill = state.testing
        ? colors.surfaceContainerHigh
        : tierColor.withValues(alpha: dark ? 0.16 : 0.10);
    return TextButton(
      // 测试中保持手势响应并静默吞掉点击, 防止穿透触发外层节点卡跳转.
      onPressed: () {
        if (state.testing) return;
        HapticFeedback.lightImpact();
        showTestError(context, state.testDelays());
      },
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        backgroundColor: fill,
        foregroundColor: state.testing ? colors.onSurfaceVariant : tierColor,
        enabledMouseCursor: state.testing
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        shape: StadiumBorder(
          side: BorderSide(
            color: state.testing
                ? Colors.transparent
                : tierColor.withValues(alpha: dark ? 0.28 : 0.20),
          ),
        ),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      child: Text(state.testing ? '测试中' : delayLabel(state, id) ?? '测延迟'),
    );
  }
}
