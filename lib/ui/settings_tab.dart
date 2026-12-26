// 设置标签: 外观, 版本.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'card_group.dart';
import 'page_header.dart';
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
