// 规则页: 自己指定某个网址或 IP 走代理还是直连, 优先于广告拦截和默认规则. 只在规则模式下生效.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'card_group.dart';
import 'dialogs.dart';
import 'messages.dart';
import 'row_card.dart';

class RulePage extends StatelessWidget {
  const RulePage({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    RowItem row(String title, {required bool direct, VoidCallback? onTap}) =>
        RowItem(
          title: title,
          result: direct ? '直连' : '代理',
          resultColor: direct ? muted : null,
          onTap: onTap,
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('规则'),
        actions: [
          IconButton(
            tooltip: '添加规则',
            onPressed: () => showRuleDialog(context, state),
            icon: const Icon(Icons.add_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) => CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            if (state.siteRules.isNotEmpty) ...[
              SliverRowCard(
                rows: [
                  for (final rule in state.siteRules)
                    row(
                      rule.site,
                      direct: rule.direct,
                      onTap: () => showRuleDialog(context, state, rule),
                    ),
                ],
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: CardGroup(
                  children: [
                    SwitchListTile(
                      title: const Text('拦截广告'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      value: state.blockAds,
                      onChanged: (value) => showVpnError(
                        ScaffoldMessenger.of(context),
                        state.setBlockAds(value),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Text(
                  '默认',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: muted,
                  ),
                ),
              ),
            ),
            // 与 singbox_config.dart 里的分流规则一致.
            SliverRowCard(
              rows: [
                row('局域网', direct: true),
                row('国内网址和 IP', direct: true),
                row('其他', direct: false),
              ],
            ),
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
