// 首页标签: 连接, 当前节点与延迟, 模式, 网速.
import 'package:material_ui/material_ui.dart';

import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'connect_card.dart';
import 'labels.dart';
import 'messages.dart';
import 'page_header.dart';
import 'sliding_selector.dart';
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
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const PageHeader('Kite'),
        ConnectCard(
          status: state.status,
          onPressed: () => showVpnError(
            ScaffoldMessenger.of(context),
            started ? state.disconnect() : state.connect(),
          ),
        ),
        _gap,
        _NodeCard(state: state, onTap: onOpenConfig),
        _gap,
        SoftCard(
          child: Column(
            children: [
              const CardHeader(icon: Icons.alt_route_rounded, label: '模式'),
              const SizedBox(height: 14),
              SlidingSelector(
                options: const {
                  RouteMode.rule: '规则',
                  RouteMode.global: '全局',
                  RouteMode.direct: '直连',
                },
                value: state.mode,
                onChanged: (mode) => showVpnError(
                  ScaffoldMessenger.of(context),
                  state.setMode(mode),
                ),
              ),
            ],
          ),
        ),
        _gap,
        // 放在最后, 连上后出现时不会推动上面的卡片.
        AnimatedSwitcher(
          duration: motionDuration(context),
          child: started
              ? ValueListenableBuilder(
                  valueListenable: state.traffic,
                  builder: (_, data, _) =>
                      SpeedCard(history: data.history, total: data.total),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// 当前节点: 点卡片去换节点, 点右侧延迟重新测试.
class _NodeCard extends StatelessWidget {
  const _NodeCard({required this.state, required this.onTap});

  final AppState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SoftCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Column(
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
          // 高度固定, 连上后出现延迟按钮时卡片不跳动.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    selectedName(state),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (state.status == VpnStatus.started)
                  _delayButton(context, colors),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _delayButton(BuildContext context, ColorScheme colors) {
    final id = activeNode(state)?.id;
    return TextButton(
      onPressed: state.testing
          ? null
          : () => showTestError(context, state.testDelays()),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.only(left: 16),
        alignment: Alignment.centerRight,
        foregroundColor: delayTimedOut(state, id)
            ? colors.error
            : colors.primary,
        textStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      child: Text(state.testing ? '测试中' : delayLabel(state, id) ?? '测延迟'),
    );
  }
}
