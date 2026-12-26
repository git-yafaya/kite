// 关于页: Kite 和内核的版本.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'card_group.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('关于')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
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
