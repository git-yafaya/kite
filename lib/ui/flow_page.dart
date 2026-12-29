// 流量去向页: 每个网址走的哪个节点还是直连, 新的在最上面, 点一下可以给它设规则. 只在页面打开且已连接时读取.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'dialogs.dart';
import 'labels.dart';
import 'row_card.dart';
import 'search_field.dart';
import 'sliding_selector.dart';

enum _Filter { all, proxy, direct }

class FlowPage extends StatefulWidget {
  const FlowPage({super.key, required this.state});

  final AppState state;

  @override
  State<FlowPage> createState() => _FlowPageState();
}

class _FlowPageState extends State<FlowPage> {
  List<SiteFlow> _flows = const [];
  _Filter _filter = _Filter.all;
  String _query = '';
  StreamSubscription<List<SiteFlow>>? _subscription;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_followStatus);
    _followStatus();
  }

  @override
  void dispose() {
    widget.state.removeListener(_followStatus);
    _subscription?.cancel();
    super.dispose();
  }

  void _followStatus() {
    final connected = widget.state.status == VpnStatus.started;
    if (connected == (_subscription != null)) return;
    setState(() {
      if (connected) {
        _subscription = widget.state.flows().listen(
          (flows) => setState(() => _flows = flows),
        );
      } else {
        _subscription!.cancel();
        _subscription = null;
        _flows = const [];
      }
    });
  }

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
                SearchField(
                  hint: '搜索网址',
                  onChanged: (query) => setState(() => _query = query),
                ),
              ],
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      _subscription == null
                          ? '连接后可查看流量去向'
                          : _flows.isEmpty
                          ? '暂无流量'
                          : '没有符合的网址',
                      style: TextStyle(
                        fontSize: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                : CustomScrollView(
                    slivers: [
                      SliverRowCard(
                        rows: [for (final flow in visible) _row(flow, colors)],
                      ),
                      SliverPadding(
                        padding: EdgeInsets.only(
                          bottom: 16 + MediaQuery.paddingOf(context).bottom,
                        ),
                      ),
                    ],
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
            '${direct == null ? _nodeName(flow.nodeId!) : directReasonLabel(direct)}'
            ' · ${formatBytes(flow.bytes)}',
      ),
      result: direct == null ? '代理' : '直连',
      resultColor: direct == null ? null : colors.onSurfaceVariant,
      onTap: () => showFlowRuleDialog(context, widget.state, flow),
    );
  }

  /// 订阅刷新后, 旧节点可能已经不在了.
  String _nodeName(String id) =>
      widget.state.nodes.where((node) => node.id == id).firstOrNull?.name ??
      '已删除的节点';
}
