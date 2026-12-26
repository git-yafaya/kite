// 节点标签: 两列卡片, 点卡片切换节点, 点右上角编辑.
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'labels.dart';
import 'page_header.dart';
import 'soft_card.dart';

class NodesTab extends StatelessWidget {
  const NodesTab({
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
    final canTest = state.status == VpnStatus.started && !state.testing;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          sliver: SliverToBoxAdapter(
            child: PageHeader(
              '节点',
              actions: [
                IconButton(
                  tooltip: '测延迟',
                  onPressed: canTest ? state.testDelays : null,
                  icon: state.testing
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt_rounded),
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
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 240,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              // 两行名称加一行说明的高度, 随系统字体一起放大.
              mainAxisExtent: 40 + MediaQuery.textScalerOf(context).scale(64),
            ),
            itemCount: nodes.length + 1,
            itemBuilder: (context, index) => index == 0
                ? _NodeCard(
                    name: '自动',
                    detail: state.autoPick?.name ?? '选最快的节点',
                    selected: state.selected == autoTag,
                    onTap: () => state.select(autoTag),
                  )
                : _nodeCard(nodes[index - 1]),
          ),
        ),
      ],
    );
  }

  Widget _nodeCard(Node node) => _NodeCard(
    name: node.name,
    detail: protocolName(node),
    delay: delayLabel(state, node.id),
    timedOut:
        state.delays.containsKey(node.id) && state.delays[node.id] == null,
    selected: state.selected == node.id,
    onTap: () => state.select(node.id),
    onEdit: () => onEdit(node),
  );
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.name,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.delay,
    this.timedOut = false,
    this.onEdit,
  });

  final String name;
  final String detail;
  final String? delay;
  final bool timedOut;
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
                    padding: EdgeInsets.only(right: onEdit == null ? 0 : 24),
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
