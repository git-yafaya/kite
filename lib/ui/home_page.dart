// 首页: 连接状态与速度, 模式切换, 节点列表.
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'messages.dart';
import 'node_page.dart';
import 'sliding_selector.dart';
import 'theme.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  Future<void> _addNode(BuildContext context) async {
    final result = await showImportDialog(context, state);
    if (result == ImportResult.manual && context.mounted) _openNode(context);
  }

  void _openNode(BuildContext context, [Node? node]) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => NodePage(state: state, node: node),
    ),
  );

  Future<void> _toggle(BuildContext context) => showVpnError(
    ScaffoldMessenger.of(context),
    state.status == VpnStatus.started ? state.disconnect() : state.connect(),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => state.nodes.isEmpty
            ? _EmptyState(onAdd: () => _addNode(context))
            : _content(context),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final started = state.status == VpnStatus.started;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
            children: [
              _StatusHeader(state),
              const SizedBox(height: 28),
              SlidingSelector(
                options: const {
                  RouteMode.rule: '规则',
                  RouteMode.global: '全局',
                  RouteMode.direct: '直连',
                },
                value: state.mode,
                onChanged: state.setMode,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '节点',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    tooltip: '测延迟',
                    onPressed: started && !state.testing
                        ? state.testDelays
                        : null,
                    icon: const Icon(Icons.speed),
                  ),
                  IconButton(
                    tooltip: '添加节点',
                    onPressed: () => _addNode(context),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _NodeList(
                state: state,
                onEdit: (node) => _openNode(context, node),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: started || state.status == VpnStatus.stopped
                  ? () => _toggle(context)
                  : null,
              child: Text(switch (state.status) {
                VpnStatus.stopped => '连接',
                VpnStatus.starting => '正在连接',
                VpnStatus.started => '断开',
                VpnStatus.stopping => '正在断开',
              }),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '还没有节点',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: onAdd, child: const Text('添加节点')),
      ],
    ),
  );
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader(this.state);

  final AppState state;

  String get _nodeName {
    if (state.selected != autoTag) {
      return state.nodes.firstWhere((node) => node.id == state.selected).name;
    }
    final pick = state.autoPick;
    return pick == null ? '自动' : '自动 · ${pick.name}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (:up, :down) = state.traffic ?? (up: 0, down: 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _nodeName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          state.status == VpnStatus.started
              ? '↑ ${formatSpeed(up)}   ↓ ${formatSpeed(down)}'
              : '未连接',
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _NodeList extends StatelessWidget {
  const _NodeList({required this.state, required this.onEdit});

  static const _rowHeight = 56.0;

  final AppState state;
  final ValueChanged<Node> onEdit;

  @override
  Widget build(BuildContext context) {
    final nodes = state.nodes;
    final index = 1 + nodes.indexWhere((node) => node.id == state.selected);
    return Stack(
      children: [
        AnimatedPositioned(
          duration: motionDuration(context),
          curve: Curves.easeOutCubic,
          top: index * _rowHeight,
          left: 0,
          right: 0,
          height: _rowHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        Column(
          children: [
            _row(context, tag: autoTag, name: '自动'),
            for (final node in nodes)
              _row(context, tag: node.id, name: node.name, node: node),
          ],
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context, {
    required String tag,
    required String name,
    Node? node,
  }) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: _rowHeight,
      child: Semantics(
        selected: tag == state.selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => state.select(tag),
          child: Row(
            children: [
              const SizedBox(width: 14),
              Expanded(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (state.delays.containsKey(tag))
                Text(
                  switch (state.delays[tag]) {
                    null => '超时',
                    final delay => '$delay ms',
                  },
                  style: TextStyle(
                    color: state.delays[tag] == null
                        ? colors.error
                        : colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (node != null)
                IconButton(
                  tooltip: '编辑 $name',
                  onPressed: () => onEdit(node),
                  color: colors.onSurfaceVariant,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 字节每秒转成带单位的文字, 按 1024 进位.
String formatSpeed(int bytes) {
  const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${unit == 0 ? bytes : value.toStringAsFixed(1)} ${units[unit]}';
}
