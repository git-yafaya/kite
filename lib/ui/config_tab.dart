// 配置标签: 每个来源一张卡, 一行一个节点, 点一下切换; 手动添加的可编辑.
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../config/subscription.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'labels.dart';
import 'messages.dart';
import 'page_header.dart';
import 'row_card.dart';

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
    List<RowItem> rowsOf(String? subscriptionId) => [
      for (final node in state.nodes)
        if (node.subscriptionId == subscriptionId) _nodeRow(context, node),
    ];
    final own = rowsOf(null);
    // 正在连接或断开时内核在切换, 等一下才能测.
    final canTest =
        state.status == VpnStatus.started || state.status == VpnStatus.stopped;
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
                  onPressed: canTest
                      ? () => showTestError(context, state.testExits())
                      : null,
                ),
                _TestButton(
                  tooltip: '测延迟',
                  icon: Icons.bolt_rounded,
                  running: state.testing,
                  onPressed: canTest
                      ? () => showTestError(context, state.testDelays())
                      : null,
                ),
                IconButton(
                  tooltip: '添加订阅或节点',
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
        ),
        SliverRowCard(rows: [_autoRow(context)]),
        if (own.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          SliverRowCard(rows: own),
        ],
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
          SliverRowCard(rows: rowsOf(subscription.id)),
        ],
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }

  RowItem _autoRow(BuildContext context) {
    final pick = state.autoPick;
    return RowItem(
      title: '自动',
      detail: TextSpan(text: pick?.name ?? '按延迟自动选择'),
      result: delayLabel(state, pick?.id),
      resultColor: _delayColor(context, pick?.id),
      selected: state.selected == autoTag,
      onTap: () =>
          showVpnError(ScaffoldMessenger.of(context), state.select(autoTag)),
    );
  }

  RowItem _nodeRow(BuildContext context, Node node) {
    final colors = Theme.of(context).colorScheme;
    final exit = exitLabel(state, node.id);
    return RowItem(
      title: node.name,
      detail: TextSpan(
        text: protocolName(node),
        children: [
          if (exit != null) ...[
            const TextSpan(text: ' · '),
            TextSpan(
              text: exit,
              style: state.exits[node.id] == null
                  ? TextStyle(color: colors.error)
                  : null,
            ),
          ],
        ],
      ),
      result: delayLabel(state, node.id),
      resultColor: _delayColor(context, node.id),
      selected: state.selected == node.id,
      onTap: () =>
          showVpnError(ScaffoldMessenger.of(context), state.select(node.id)),
      // 订阅节点刷新时会被覆盖, 改了也留不住.
      action: node.subscriptionId == null
          ? IconButton(
              tooltip: '编辑 ${node.name}',
              onPressed: () => onEdit(node),
              color: colors.onSurfaceVariant,
              icon: const Icon(Icons.edit_outlined, size: 18),
            )
          : null,
    );
  }

  Color? _delayColor(BuildContext context, String? id) =>
      delayTimedOut(state, id) ? Theme.of(context).colorScheme.error : null;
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
