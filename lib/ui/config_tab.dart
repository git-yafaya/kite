// 配置标签: 自动选择单独一行, 其余两列卡片, 点卡片切换节点; 手动添加的可编辑, 订阅的按来源分组.
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../config/subscription.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'labels.dart';
import 'messages.dart';
import 'page_header.dart';
import 'soft_card.dart';

class ConfigTab extends StatelessWidget {
  const ConfigTab({
    super.key,
    required this.state,
    required this.onAdd,
    required this.onEdit,
  });

  final AppState state;
  final VoidCallback onAdd;
  final ValueChanged<Node> onEdit;

  @override
  Widget build(BuildContext context) {
    final nodes = state.nodes;
    final connected = state.status == VpnStatus.started;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          sliver: SliverToBoxAdapter(
            child: PageHeader(
              '配置',
              actions: [
                _TestButton(
                  tooltip: '测出口 IP',
                  icon: Icons.public_rounded,
                  running: state.testingExits,
                  onPressed: connected ? state.testExits : null,
                ),
                _TestButton(
                  tooltip: '测延迟',
                  icon: Icons.bolt_rounded,
                  running: state.testing,
                  onPressed: connected ? state.testDelays : null,
                ),
                IconButton(
                  tooltip: '添加节点',
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverToBoxAdapter(child: _AutoCard(state: state)),
        ),
        _grid(context, [
          for (final node in nodes)
            if (node.subscriptionId == null) _nodeCard(node),
        ]),
        for (final subscription in state.subscriptions) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            sliver: SliverToBoxAdapter(
              child: _SubscriptionHeader(
                state: state,
                subscription: subscription,
              ),
            ),
          ),
          _grid(context, [
            for (final node in nodes)
              if (node.subscriptionId == subscription.id) _nodeCard(node),
          ]),
        ],
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }

  Widget _grid(BuildContext context, List<Widget> cards) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverGrid.list(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        // 字体放大到一定程度后改成一列, 协议和延迟才放得下.
        maxCrossAxisExtent: MediaQuery.textScalerOf(context).scale(240),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        // 两行名称加一行说明 (测过出口再加一行) 的高度, 随系统字体一起放大.
        mainAxisExtent:
            32 +
            MediaQuery.textScalerOf(context)
                .scale(state.testingExits || state.exits.isNotEmpty ? 80 : 62),
      ),
      children: cards,
    ),
  );

  Widget _nodeCard(Node node) => _NodeCard(
    name: node.name,
    detail: protocolName(node),
    delay: delayLabel(state, node.id),
    timedOut: delayTimedOut(state, node.id),
    exit: exitLabel(state, node.id),
    exitFailed: state.exits[node.id] == null,
    selected: state.selected == node.id,
    onTap: () => state.select(node.id),
    // 订阅节点刷新时会被覆盖, 改了也留不住.
    onEdit: node.subscriptionId == null ? () => onEdit(node) : null,
  );
}

/// 测试进行中显示转圈, 不能重复点.
class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.tooltip,
    required this.icon,
    required this.running,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool running;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: running ? null : onPressed,
    icon: running
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon),
  );
}

class _AutoCard extends StatelessWidget {
  const _AutoCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => SoftCard(
    selected: state.selected == autoTag,
    onTap: () => state.select(autoTag),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
    child: Row(
      children: [
        const Text(
          '自动',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            state.autoPick?.name ?? '选最快的节点',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SubscriptionHeader extends StatelessWidget {
  const _SubscriptionHeader({required this.state, required this.subscription});

  final AppState state;
  final Subscription subscription;

  Future<void> _delete(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmDelete(context, subscription.name)) return;
    await showVpnError(messenger, state.removeSubscription(subscription.id));
  }

  @override
  Widget build(BuildContext context) {
    final refreshing = state.refreshing.contains(subscription.id);
    return Row(
      children: [
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            subscription.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        IconButton(
          tooltip: '刷新订阅',
          onPressed: refreshing
              ? null
              : () => showSubscriptionResult(
                  ScaffoldMessenger.of(context),
                  state.refreshSubscription(subscription),
                ),
          icon: refreshing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
        IconButton(
          tooltip: '删除订阅',
          onPressed: refreshing ? null : () => _delete(context),
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
        ),
      ],
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.name,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.delay,
    this.timedOut = false,
    this.exit,
    this.exitFailed = false,
    this.onEdit,
  });

  final String name;
  final String detail;
  final String? delay;
  final bool timedOut;
  final String? exit;
  final bool exitFailed;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SoftCard(
      selected: selected,
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: onEdit == null ? 0 : 28),
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (delay case final delay?)
                      Text(
                        delay,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: timedOut ? colors.error : colors.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                if (exit case final exit?)
                  Text(
                    exit,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: exitFailed
                          ? colors.error
                          : colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          if (onEdit != null)
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: '编辑 $name',
                onPressed: onEdit,
                color: colors.onSurfaceVariant,
                icon: const Icon(Icons.edit_outlined, size: 17),
              ),
            ),
        ],
      ),
    );
  }
}
