// 主框架: 首页和节点两个标签, 左右滑动切换; 没有节点时只显示添加入口.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'home_tab.dart';
import 'kite_mark.dart';
import 'nav_bar.dart';
import 'node_page.dart';
import 'nodes_tab.dart';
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

  @override
  Widget build(BuildContext context) {
    // 首页没有 AppBar, 状态栏图标的深浅要自己指定.
    final light = Theme.of(context).brightness == Brightness.light;
    return AnnotatedRegion(
      value: (light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light)
          .copyWith(statusBarColor: Colors.transparent),
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => state.nodes.isEmpty
            ? Scaffold(body: _EmptyState(onAdd: () => _addNode(context)))
            : _Tabs(
                state: state,
                onAdd: () => _addNode(context),
                onEdit: (node) => _openNode(context, node),
              ),
      ),
    );
  }
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.state, required this.onAdd, required this.onEdit});

  final AppState state;
  final VoidCallback onAdd;
  final ValueChanged<Node> onEdit;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  static const _nodesTab = 1;

  final _pages = PageController();
  int _tab = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _showTab(int index) {
    final duration = motionDuration(context);
    if (duration == Duration.zero) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    // 内容从悬浮导航下方穿过, 底部留白由各标签按 MediaQuery 补上.
    extendBody: true,
    body: SafeArea(
      bottom: false,
      child: PageView(
        controller: _pages,
        onPageChanged: (index) => setState(() => _tab = index),
        children: [
          HomeTab(state: widget.state, onOpenNodes: () => _showTab(_nodesTab)),
          NodesTab(
            state: widget.state,
            onAdd: widget.onAdd,
            onEdit: widget.onEdit,
          ),
        ],
      ),
    ),
    bottomNavigationBar: NavBar(
      items: const [
        (icon: Icons.home_rounded, label: '首页'),
        (icon: Icons.dns_rounded, label: '节点'),
      ],
      index: _tab,
      onChanged: _showTab,
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KiteMark(size: 96, color: colors.primary),
          const SizedBox(height: 24),
          Text(
            '还没有节点',
            style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onAdd, child: const Text('添加节点')),
        ],
      ),
    );
  }
}
