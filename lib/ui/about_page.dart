// 关于页: Kite 和内核的版本，手动检查正式版。
import 'package:flutter/services.dart';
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
        const SizedBox(height: 12),
        CardGroup(children: [_UpdateRow(state: state)]),
      ],
    ),
  );
}

class _UpdateRow extends StatefulWidget {
  const _UpdateRow({required this.state});
  final AppState state;

  @override
  State<_UpdateRow> createState() => _UpdateRowState();
}

class _UpdateRowState extends State<_UpdateRow> {
  bool _checking = false;
  String? _message;

  Future<void> _check() async {
    final state = widget.state;
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      await state.checkForUpdate();
      if (state.availableUpdate == null) _message = '已是最新版本';
    } on UpdateException catch (error) {
      _message = error.message;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _open(AppRelease release) async {
    final opened = await widget.state.openRelease(release);
    if (opened || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('没有可用的浏览器'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: release.page.toString())),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.state.availableUpdate;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      title: Text(
        release == null ? '检查更新' : '查看新版本',
        style: const TextStyle(fontSize: 15),
      ),
      // 结果和版本号都放在右边, 检查前后行高不变.
      trailing: _checking
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '正在检查',
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  release?.version ?? _message ?? '',
                  style: TextStyle(fontSize: 15, color: muted),
                ),
                if (release != null) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.open_in_new_rounded, size: 18, color: muted),
                ],
              ],
            ),
      onTap: _checking
          ? null
          : release == null
          ? _check
          : () => _open(release),
    );
  }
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
