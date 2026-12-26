// 设置标签: 分应用代理, 规则, 外观, 流量去向, 日志, 版本.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'app_scope_page.dart';
import 'card_group.dart';
import 'flow_page.dart';
import 'labels.dart';
import 'log_page.dart';
import 'page_header.dart';
import 'rule_page.dart';
import 'sliding_selector.dart';
import 'soft_card.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.fromLTRB(
      16,
      8,
      16,
      16 + MediaQuery.paddingOf(context).bottom,
    ),
    children: [
      const PageHeader('设置'),
      _LinkCard(
        icon: Icons.apps_rounded,
        label: '分应用代理',
        value: appScopeLabel(state),
        page: AppScopePage(state: state),
      ),
      const SizedBox(height: 12),
      _LinkCard(
        icon: Icons.rule_rounded,
        label: '规则',
        value: state.siteRules.isEmpty ? '' : '${state.siteRules.length} 条',
        page: RulePage(state: state),
      ),
      const SizedBox(height: 12),
      SoftCard(
        child: Column(
          children: [
            const CardHeader(icon: Icons.contrast_rounded, label: '外观'),
            const SizedBox(height: 14),
            ValueListenableBuilder(
              valueListenable: state.appearance,
              builder: (_, appearance, _) => SlidingSelector(
                options: const {
                  Appearance.system: '跟随系统',
                  Appearance.light: '浅色',
                  Appearance.dark: '深色',
                },
                value: appearance,
                onChanged: state.setAppearance,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _LinkCard(
        icon: Icons.route_rounded,
        label: '流量去向',
        page: FlowPage(state: state),
      ),
      const SizedBox(height: 12),
      _LinkCard(
        icon: Icons.notes_rounded,
        label: '日志',
        page: LogPage(state: state),
      ),
      const SizedBox(height: 12),
      FutureBuilder(
        future: state.versions,
        builder: (_, snapshot) {
          // requireData 会把平台侧的错误原样抛出.
          final versions = snapshot.connectionState == ConnectionState.done
              ? snapshot.requireData
              : null;
          return CardGroup(
            children: [
              _InfoRow('Kite', versions?.app ?? ''),
              _InfoRow('sing-box 内核', versions?.core ?? ''),
            ],
          );
        },
      ),
    ],
  );
}

/// 点开进入下一级页面的卡片.
class _LinkCard extends StatelessWidget {
  const _LinkCard({
    required this.icon,
    required this.label,
    required this.page,
    this.value = '',
  });

  final IconData icon;
  final String label;
  final String value;
  final Widget page;

  @override
  Widget build(BuildContext context) => SoftCard(
    onTap: () =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page)),
    child: CardHeader(
      icon: icon,
      label: label,
      trailing: Row(
        children: [
          Text(value, style: const TextStyle(fontSize: 15)),
          const SizedBox(width: 4),
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}
