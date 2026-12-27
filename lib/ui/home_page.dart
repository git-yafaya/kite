// 主框架: 首页, 配置, 设置三个标签, 左右滑动切换.
import 'package:material_ui/material_ui.dart';

import '../config/node.dart';
import '../state/app_state.dart';
import 'config_tab.dart';
import 'dashboard_tab.dart';
import 'dialogs.dart';
import 'empty_state.dart';
import 'messages.dart';
import 'nav_bar.dart';
import 'node_page.dart';
import 'settings_tab.dart';
import 'theme.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  Future<void> _add(BuildContext context) async {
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
    // 标签页没有 AppBar, 状态栏图标的深浅要自己指定.
    return AnnotatedRegion(
      value: systemBars(Theme.of(context).brightness),
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => _Tabs(
          state: state,
          onAdd: () => _add(context),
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
  static const _configTab = 1;

  final _pages = PageController();
  int _tab = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // 连接后 Kite 常驻后台，只在启动时检查会一连几天不更新。
    _lifecycle = AppLifecycleListener(onResume: _refreshDaily);
    WidgetsBinding.instance.addPostFrameCallback((_) => _launch());
  }

  Future<void> _launch() async {
    await showVpnError(ScaffoldMessenger.of(context), widget.state.launched());
    // 等自动连接有了结果再下载，需要代理才能访问的地址也能用上。
    if (mounted) await _refreshDaily();
  }

  Future<void> _refreshDaily() =>
      showVpnError(ScaffoldMessenger.of(context), widget.state.refreshDaily());

  @override
  void dispose() {
    _lifecycle.dispose();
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
  Widget build(BuildContext context) {
    final empty = widget.state.nodes.isEmpty;
    return Scaffold(
      // 内容从悬浮导航下方穿过, 底部留白由各标签按 MediaQuery 补上.
      extendBody: true,
      body: SafeArea(
        bottom: false,
        child: PageView(
          controller: _pages,
          onPageChanged: (index) => setState(() => _tab = index),
          children: [
            if (empty)
              EmptyState(
                title: 'Kite',
                scene: EmptyScene.flying,
                onAdd: widget.onAdd,
              )
            else
              DashboardTab(
                state: widget.state,
                onOpenConfig: () => _showTab(_configTab),
              ),
            if (empty)
              EmptyState(
                title: '配置',
                scene: EmptyScene.resting,
                onAdd: widget.onAdd,
              )
            else
              ConfigTab(
                state: widget.state,
                onAdd: widget.onAdd,
                onEdit: widget.onEdit,
              ),
            SettingsTab(state: widget.state),
          ],
        ),
      ),
      bottomNavigationBar: NavBar(
        items: const [
          (icon: Icons.home_rounded, label: '首页'),
          (icon: Icons.dns_rounded, label: '配置'),
          (icon: Icons.settings_rounded, label: '设置'),
        ],
        index: _tab,
        onChanged: _showTab,
      ),
    );
  }
}
