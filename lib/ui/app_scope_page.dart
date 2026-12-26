// 分应用代理页: 选择哪些应用走代理. 离开页面或切到后台时才生效, 免得每勾一次都重连.
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'messages.dart';
import 'sliding_selector.dart';
import 'theme.dart';

class AppScopePage extends StatefulWidget {
  const AppScopePage({super.key, required this.state});

  final AppState state;

  @override
  State<AppScopePage> createState() => _AppScopePageState();
}

class _AppScopePageState extends State<AppScopePage> {
  late final AppLifecycleListener _lifecycle;
  final _icons = <String, Future<Uint8List>>{};
  late AppScope _scope = widget.state.appScope;
  late Set<String> _selected;
  String _query = '';

  /// 用户安装的在前, 系统应用在后, 各自把打开页面时已选的排在最前; 读取完成前为 null.
  ({List<InstalledApp> user, List<InstalledApp> system})? _apps;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _save);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final apps = await widget.state.installedApps();
    if (!mounted) return;
    // 去掉已经卸载的.
    final selected = widget.state.scopedApps.intersection({
      for (final app in apps) app.package,
    });
    List<InstalledApp> group(bool system) => [
      for (final first in [true, false])
        for (final app in apps)
          if (app.system == system && selected.contains(app.package) == first)
            app,
    ];
    setState(() {
      _selected = selected;
      _apps = (user: group(false), system: group(true));
    });
  }

  void _save() {
    if (_apps == null) return;
    showVpnError(
      ScaffoldMessenger.of(context),
      widget.state.setAppScope(_scope, {..._selected}),
    );
  }

  List<InstalledApp> _matching(List<InstalledApp> apps) {
    final query = _query.trim().toLowerCase();
    return [
      for (final app in apps)
        if (app.label.toLowerCase().contains(query) ||
            app.package.toLowerCase().contains(query))
          app,
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _save();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('分应用代理')),
      body: switch (_apps) {
        null => const Center(child: CircularProgressIndicator()),
        final apps => _content(apps.user, apps.system),
      },
    ),
  );

  Widget _content(List<InstalledApp> user, List<InstalledApp> system) {
    final colors = Theme.of(context).colorScheme;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          sliver: SliverToBoxAdapter(
            child: SlidingSelector(
              color: colors.surfaceContainer,
              options: const {
                AppScope.all: '全部',
                AppScope.include: '仅选中',
                AppScope.exclude: '排除选中',
              },
              value: _scope,
              onChanged: (scope) => setState(() => _scope = scope),
            ),
          ),
        ),
        if (_scope != AppScope.all) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            sliver: SliverToBoxAdapter(
              child: TextField(
                autocorrect: false,
                onChanged: (query) => setState(() => _query = query),
                decoration: InputDecoration(
                  hintText: '搜索',
                  isDense: true,
                  fillColor: colors.surfaceContainer,
                  border: _searchBorder(Colors.transparent),
                  enabledBorder: _searchBorder(Colors.transparent),
                  focusedBorder: _searchBorder(colors.outline),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          ..._group(null, _matching(user)),
          ..._group('系统应用', _matching(system)),
        ],
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }

  OutlineInputBorder _searchBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(cardRadius),
    borderSide: BorderSide(color: color),
  );

  List<Widget> _group(String? title, List<InstalledApp> apps) {
    if (apps.isEmpty) return const [];
    final colors = Theme.of(context).colorScheme;
    return [
      if (title != null)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          sliver: SliverToBoxAdapter(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: DecoratedSliver(
          decoration: ShapeDecoration(
            color: colors.surfaceContainer,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(cardRadius),
            ),
          ),
          sliver: SliverPadding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            sliver: SliverList.builder(
              itemCount: apps.length,
              itemBuilder: (_, index) => _row(apps[index]),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _row(InstalledApp app) => Material(
    type: MaterialType.transparency,
    child: CheckboxListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      secondary: SizedBox.square(
        dimension: 36,
        child: FutureBuilder(
          future: _icons[app.package] ??= widget.state.appIcon(app.package),
          builder: (_, snapshot) => switch (snapshot.data) {
            null => const SizedBox.shrink(),
            final icon => Image.memory(icon, excludeFromSemantics: true),
          },
        ),
      ),
      title: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      value: _selected.contains(app.package),
      onChanged: (checked) => setState(
        () => checked!
            ? _selected.add(app.package)
            : _selected.remove(app.package),
      ),
    ),
  );
}
