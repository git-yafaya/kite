// 分应用代理页: 选择哪些应用走代理, 直观展示已选数量与图标柔和淡入过渡. 离开页面或切到后台时才生效.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/singbox_config.dart';
import '../state/app_state.dart';
import 'messages.dart';
import 'page_parts.dart';
import 'row_card.dart';
import 'search_field.dart';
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

  /// 含没有安装的: 换手机恢复备份后, 应用可能还没装完.
  late final _selected = {...widget.state.scopedApps};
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
    List<InstalledApp> group(bool system) => [
      for (final first in [true, false])
        for (final app in apps)
          if (app.system == system && _selected.contains(app.package) == first)
            app,
    ];
    setState(() => _apps = (user: group(false), system: group(true)));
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

  String _scopeSummary() => switch (_scope) {
    AppScope.all => '全部应用均经过 VPN',
    AppScope.include => '仅选中的应用经过 VPN',
    AppScope.exclude => '选中的应用不经过 VPN',
  };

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
    final matchingUser = _matching(user);
    final matchingSystem = _matching(system);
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
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          sliver: SliverToBoxAdapter(
            child: SearchField(
              hint: '搜索应用或包名',
              onChanged: (query) => setState(() => _query = query),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(child: SectionTitle(_scopeSummary())),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: ShapeDecoration(
                      color: _scope == AppScope.all
                          ? colors.surfaceContainerHigh
                          : colors.primaryContainer,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      '已选 ${_selected.length} 个',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _scope == AppScope.all
                            ? colors.onSurfaceVariant
                            : colors.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ..._group(null, matchingUser),
        ..._group('系统应用', matchingSystem),
        if (matchingUser.isEmpty && matchingSystem.isEmpty)
          const SliverPadding(
            padding: EdgeInsets.only(top: 48),
            sliver: SliverToBoxAdapter(child: EmptyText('没有符合的应用')),
          ),
        const SliverBottomGap(),
      ],
    );
  }

  List<Widget> _group(String? title, List<InstalledApp> apps) => [
    if (title != null && apps.isNotEmpty)
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        sliver: SliverToBoxAdapter(child: SectionTitle(title)),
      ),
    if (apps.isNotEmpty)
      SliverCard(
        padding: const EdgeInsets.symmetric(vertical: 8),
        sliver: SliverList.builder(
          itemCount: apps.length,
          itemBuilder: (_, index) => _row(apps[index]),
        ),
      ),
  ];

  Widget _row(InstalledApp app) => Material(
    type: MaterialType.transparency,
    child: CheckboxListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      secondary: _AppIcon(
        label: app.label,
        future: _icons[app.package] ??= widget.state.appIcon(app.package),
      ),
      title: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      value: _selected.contains(app.package),
      onChanged: (checked) {
        HapticFeedback.selectionClick();
        setState(() {
          checked! ? _selected.add(app.package) : _selected.remove(app.package);
          // "全部" 下名单不起作用, 动手挑应用就是要用名单.
          if (_scope == AppScope.all) _scope = AppScope.include;
        });
      },
    ),
  );
}

/// 应用图标加载时提供柔和圆角占位底, 加载完成后平滑淡入.
class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.label, required this.future});

  final String label;
  final Future<Uint8List> future;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initial = label.trim().isEmpty ? '?' : label.trim().characters.first;
    final placeholder = Container(
      key: const ValueKey('placeholder'),
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(9),
      ),
      child: ExcludeSemantics(
        child: Text(
          initial,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );
    return SizedBox.square(
      dimension: 36,
      child: FutureBuilder(
        future: future,
        builder: (context, snapshot) => AnimatedSwitcher(
          duration: motionDuration(context),
          child: switch (snapshot.data) {
            null => placeholder,
            final icon => ClipRRect(
              key: const ValueKey('icon'),
              borderRadius: BorderRadius.circular(9),
              child: Image.memory(
                icon,
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
            ),
          },
        ),
      ),
    );
  }
}
