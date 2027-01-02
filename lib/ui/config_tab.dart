// 配置标签: 支持按延迟排序与快速搜索过滤, 每个来源一张卡, 点一下切换; 手动添加的可编辑.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../config/subscription.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'labels.dart';
import 'messages.dart';
import 'page_header.dart';
import 'page_parts.dart';
import 'row_card.dart';
import 'search_field.dart';
import 'theme.dart';

class ConfigTab extends StatefulWidget {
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
  State<ConfigTab> createState() => _ConfigTabState();
}

class _ConfigTabState extends State<ConfigTab>
    with AutomaticKeepAliveClientMixin {
  static const _autoExpandSearchThreshold = 8;

  bool _sortByDelay = false;
  bool? _searchOpen;
  String _query = '';

  AppState get state => widget.state;

  @override
  bool get wantKeepAlive => true;

  bool get _showSearch =>
      _query.isNotEmpty ||
      (_searchOpen ?? (state.nodes.length >= _autoExpandSearchThreshold));

  void _toggleSearch() {
    HapticFeedback.selectionClick();
    final next = !_showSearch;
    setState(() {
      _searchOpen = next;
      if (!next) _query = '';
    });
  }

  void _toggleSort() {
    HapticFeedback.selectionClick();
    setState(() => _sortByDelay = !_sortByDelay);
  }

  bool _matches(Node node, String query) {
    if (query.isEmpty) return true;
    if (node.name.toLowerCase().contains(query)) return true;
    if (protocolName(node).toLowerCase().contains(query)) return true;
    final server = '${node.outbound['server'] ?? ''}'.toLowerCase();
    if (server.contains(query)) return true;
    final exit = exitLabel(state, node.id)?.toLowerCase() ?? '';
    return exit.contains(query);
  }

  /// 分组内按实测延迟升序排列: 有效延迟优先, 未测其次, 超时沉底, 同级保持原相对顺序.
  List<Node> _orderedGroup(String? subscriptionId, String query) {
    final items = <(int, Node)>[
      for (final (index, node) in state.nodes.indexed)
        if (node.subscriptionId == subscriptionId && _matches(node, query))
          (index, node),
    ];
    if (_sortByDelay) {
      int rank(Node node) {
        if (!state.delays.containsKey(node.id)) return 1;
        return state.delays[node.id] == null ? 2 : 0;
      }

      items.sort((a, b) {
        final ra = rank(a.$2), rb = rank(b.$2);
        if (ra != rb) return ra.compareTo(rb);
        if (ra == 0) {
          final da = state.delays[a.$2.id]!;
          final db = state.delays[b.$2.id]!;
          final cmp = da.compareTo(db);
          if (cmp != 0) return cmp;
        }
        return a.$1.compareTo(b.$1);
      });
    }
    return [for (final (_, node) in items) node];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    List<RowItem> rowsOf(String? subscriptionId) => [
      for (final node in _orderedGroup(subscriptionId, query))
        _nodeRow(context, node),
    ];
    final own = rowsOf(null);
    final subGroups = [
      for (final sub in state.subscriptions)
        (subscription: sub, rows: rowsOf(sub.id)),
    ];
    final totalMatched =
        own.length + subGroups.fold(0, (sum, item) => sum + item.rows.length);

    // 正在连接或断开时内核在切换, 等一下才能测.
    final canTest =
        state.status == VpnStatus.started || state.status == VpnStatus.stopped;
    const compactAction = BoxConstraints(minWidth: 42, minHeight: 42);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          sliver: SliverToBoxAdapter(
            child: PageHeader(
              '配置',
              actions: [
                IconButton(
                  tooltip: '搜索节点',
                  constraints: compactAction,
                  padding: const EdgeInsets.all(8),
                  color: _showSearch ? colors.primary : null,
                  onPressed: _toggleSearch,
                  icon: const Icon(Icons.search_rounded),
                ),
                _TestButton(
                  tooltip: '测出口 IP',
                  icon: Icons.public_rounded,
                  running: state.testingExits,
                  constraints: compactAction,
                  onPressed: canTest
                      ? () {
                          HapticFeedback.lightImpact();
                          showTestError(context, state.testExits());
                        }
                      : null,
                ),
                _TestButton(
                  tooltip: '测延迟',
                  icon: Icons.bolt_rounded,
                  running: state.testing,
                  constraints: compactAction,
                  onPressed: canTest
                      ? () {
                          HapticFeedback.lightImpact();
                          showTestError(context, state.testDelays());
                        }
                      : null,
                ),
                IconButton(
                  tooltip: '添加订阅或节点',
                  constraints: compactAction,
                  padding: const EdgeInsets.all(8),
                  onPressed: widget.onAdd,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 4),
                    Expanded(
                      child: SectionTitle(
                        query.isEmpty
                            ? '共 ${state.nodes.length} 个节点'
                            : '找到 $totalMatched / ${state.nodes.length} 个节点',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: _SortToggleChip(
                        active: _sortByDelay,
                        onTap: _toggleSort,
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: motionDuration(context),
                  curve: motionCurve,
                  alignment: Alignment.topCenter,
                  child: _showSearch
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: SearchField(
                            hint: '搜索节点名称、协议或地区',
                            onChanged: (value) => setState(() {
                              _query = value;
                              if (value.isNotEmpty) _searchOpen = true;
                            }),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
        if (query.isEmpty) SliverRowCard(rows: [_autoRow(context)]),
        if (own.isNotEmpty) ...[
          if (query.isEmpty)
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          SliverRowCard(rows: own),
        ],
        for (final (:subscription, :rows) in subGroups)
          if (query.isEmpty || rows.isNotEmpty) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
              sliver: SliverToBoxAdapter(
                child: _SubscriptionHeader(
                  state: state,
                  subscription: subscription,
                ),
              ),
            ),
            SliverRowCard(rows: rows),
          ],
        if (query.isNotEmpty && totalMatched == 0)
          const SliverPadding(
            padding: EdgeInsets.only(top: 48),
            sliver: SliverToBoxAdapter(child: EmptyText('没有符合的节点')),
          ),
        const SliverBottomGap(),
      ],
    );
  }

  RowItem _autoRow(BuildContext context) {
    final pick = state.autoPick;
    final started = state.status == VpnStatus.started;
    final fastest = started ? null : fastestTestedNode(state);
    final detailText = pick != null
        ? pick.name
        : (state.selected == autoTag && fastest != null)
        ? '最快候选 · ${fastest.name}'
        : '按延迟自动选择';
    final delayId = effectiveDelayNodeId(state);
    final showDelay =
        pick != null || (state.selected == autoTag && delayId != null);
    return RowItem(
      title: '自动',
      detail: TextSpan(text: detailText),
      result: showDelay ? delayLabel(state, pick?.id ?? delayId) : null,
      resultColor: showDelay
          ? _delayColor(context, pick?.id ?? delayId)
          : null,
      selected: state.selected == autoTag,
      onTap: () {
        HapticFeedback.selectionClick();
        showVpnError(ScaffoldMessenger.of(context), state.select(autoTag));
      },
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
      onTap: () {
        HapticFeedback.selectionClick();
        showVpnError(ScaffoldMessenger.of(context), state.select(node.id));
      },
      // 订阅节点刷新时会被覆盖, 改了也留不住.
      action: node.subscriptionId == null
          ? IconButton(
              tooltip: '编辑 ${node.name}',
              onPressed: () {
                HapticFeedback.lightImpact();
                widget.onEdit(node);
              },
              color: colors.onSurfaceVariant,
              icon: const Icon(Icons.edit_outlined, size: 18),
            )
          : null,
    );
  }

  Color? _delayColor(BuildContext context, String? id) => resolveDelayColor(
    context,
    tested: id != null && state.delays.containsKey(id),
    delay: id == null ? null : state.delays[id],
  );
}

class _SortToggleChip extends StatelessWidget {
  const _SortToggleChip({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = active ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: AnimatedContainer(
            duration: motionDuration(context),
            curve: motionCurve,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: ShapeDecoration(
              color: active ? colors.primaryContainer : colors.surfaceContainer,
              shape: StadiumBorder(
                side: BorderSide(
                  color: active
                      ? colors.primary.withValues(alpha: 0.35)
                      : context.kiteColors.cardBorder,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.swap_vert_rounded, size: 16, color: fg),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '按延迟排序',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 测试进行中显示转圈, 不能重复点.
class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.tooltip,
    required this.icon,
    required this.running,
    required this.onPressed,
    this.constraints,
  });

  final String tooltip;
  final IconData icon;
  final bool running;
  final VoidCallback? onPressed;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    constraints: constraints,
    padding: const EdgeInsets.all(8),
    onPressed: running ? null : onPressed,
    icon: running ? const Spinner() : Icon(icon),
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
        Expanded(child: SectionTitle(subscription.name)),
        IconButton(
          tooltip: '刷新订阅',
          onPressed: refreshing
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  showSubscriptionResult(
                    ScaffoldMessenger.of(context),
                    state.refreshSubscription(subscription),
                  );
                },
          icon: refreshing
              ? const Spinner()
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
