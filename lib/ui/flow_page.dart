// 流量去向页: 查看每个网址走代理还是直连, 支持按「最新 / 流量」排序及一键设规则. 只在页面打开且已连接时读取.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'connected_stream.dart';
import 'dialogs.dart';
import 'labels.dart';
import 'page_parts.dart';
import 'row_card.dart';
import 'search_field.dart';
import 'sliding_selector.dart';
import 'theme.dart';

enum _Filter { all, proxy, direct }

enum _Sort { latest, traffic }

class FlowPage extends StatefulWidget {
  const FlowPage({super.key, required this.state});

  final AppState state;

  @override
  State<FlowPage> createState() => _FlowPageState();
}

class _FlowPageState extends State<FlowPage>
    with ConnectedStream<FlowPage, List<SiteFlow>> {
  List<SiteFlow> _flows = const [];
  _Filter _filter = _Filter.all;
  _Sort _sort = _Sort.latest;
  String _query = '';

  @override
  AppState get source => widget.state;

  @override
  Stream<List<SiteFlow>> open() => widget.state.flows();

  @override
  void onData(List<SiteFlow> flows) => _flows = flows;

  @override
  void onDisconnected() => _flows = const [];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    final visible = [
      for (final flow in _flows)
        if (flow.site.toLowerCase().contains(query) &&
            switch (_filter) {
              _Filter.all => true,
              _Filter.proxy => flow.direct == null,
              _Filter.direct => flow.direct != null,
            })
          flow,
    ];
    if (_sort == _Sort.traffic) {
      visible.sort((a, b) => b.bytes.compareTo(a.bytes));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('流量去向')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              children: [
                SlidingSelector(
                  color: colors.surfaceContainer,
                  options: const {
                    _Filter.all: '全部',
                    _Filter.proxy: '代理',
                    _Filter.direct: '直连',
                  },
                  value: _filter,
                  onChanged: (filter) => setState(() => _filter = filter),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SearchField(
                        hint: '搜索网址',
                        onChanged: (query) => setState(() => _query = query),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _FlowSortSwitch(
                      value: _sort,
                      onChanged: (sort) => setState(() => _sort = sort),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? EmptyText(
                    !connected
                        ? '连接后可查看流量去向'
                        : _flows.isEmpty
                        ? '暂无流量'
                        : '没有符合的网址',
                  )
                : ScrollCardViewport(
                    child: CustomScrollView(
                      slivers: [
                        SliverRowCard(
                          rows: [
                            for (final flow in visible) _row(flow, colors),
                          ],
                        ),
                        const SliverBottomGap(),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  RowItem _row(SiteFlow flow, ColorScheme colors) {
    final direct = flow.direct;
    return RowItem(
      title: flow.site,
      detail: TextSpan(
        text:
            '${direct == null ? _nodeName(flow.nodeId) : directReasonLabel(direct)}'
            ' · ${formatBytes(flow.bytes)}',
      ),
      result: direct == null ? '代理' : '直连',
      resultColor: direct == null ? null : colors.onSurfaceVariant,
      resultPill: true,
      onTap: () => showFlowRuleDialog(context, widget.state, flow),
    );
  }

  /// 订阅刷新后, 旧节点可能已经不在了.
  String _nodeName(String? id) =>
      widget.state.nodeById(id)?.name ?? '已删除的节点';
}

/// 紧凑的「最新 / 流量」双态切换胶囊, 与搜索栏并排不占纵向空间.
class _FlowSortSwitch extends StatelessWidget {
  const _FlowSortSwitch({required this.value, required this.onChanged});

  final _Sort value;
  final ValueChanged<_Sort> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget item(_Sort option, String label) {
      final selected = value == option;
      return Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () {
            if (!selected) HapticFeedback.selectionClick();
            onChanged(option);
          },
          child: AnimatedContainer(
            duration: motionDuration(context),
            curve: motionCurve,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: ShapeDecoration(
              color: selected ? colors.primaryContainer : Colors.transparent,
              shape: StadiumBorder(
                side: BorderSide(
                  color: selected
                      ? colors.primary.withValues(alpha: 0.22)
                      : Colors.transparent,
                ),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: colors.surfaceContainer,
        shape: StadiumBorder(
          side: BorderSide(color: context.kiteColors.cardBorder),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [item(_Sort.latest, '最新'), item(_Sort.traffic, '流量')],
        ),
      ),
    );
  }
}
