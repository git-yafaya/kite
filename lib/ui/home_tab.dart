// 首页标签: 连接, 网速, 当前节点与延迟, 模式.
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

class HomeTab extends StatelessWidget {
  const HomeTab({super.key, required this.state, required this.onOpenNodes});

  static const _gap = SizedBox(height: 12);

  final AppState state;
  final VoidCallback onOpenNodes;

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
          nodeName: selectedName(state),
          onPressed: () => showVpnError(
            ScaffoldMessenger.of(context),
            started ? state.disconnect() : state.connect(),
          ),
        ),
        _gap,
        SpeedCard(history: state.trafficHistory),
        _gap,
        Row(
          children: [
            Expanded(
              child: _Tile(
                icon: Icons.dns_outlined,
                label: '节点',
                value: activeNode(state)?.name ?? '自动',
                onTap: onOpenNodes,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.bolt_rounded,
                label: '延迟',
                value: state.testing
                    ? '测试中'
                    : delayLabel(state, activeNode(state)?.id) ?? '未测试',
                onTap: started && !state.testing ? state.testDelays : null,
              ),
            ),
          ],
        ),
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
                onChanged: state.setMode,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SoftCard(
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CardHeader(icon: icon, label: label),
        const SizedBox(height: 14),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}
