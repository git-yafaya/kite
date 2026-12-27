// 关于页: Kite 和内核的版本，检查并安装正式版，更新公告。
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'card_group.dart';
import 'notice_card.dart';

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
        const SizedBox(height: 12),
        FutureBuilder(
          future: state.notice,
          builder: (_, snapshot) => snapshot.hasData
              ? ListenableBuilder(
                  listenable: state,
                  builder: (_, _) => NoticeCard(
                    _withRelease(snapshot.requireData, state.availableUpdate),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );
}

/// 新版本的公告排在随包公告的最前面.
String _withRelease(String notice, AppRelease? release) => release == null
    ? notice
    : notice.replaceFirst(
        '\n## ',
        '\n## v${release.version}\n\n${release.notice}\n\n## ',
      );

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

  Future<void> _install() async {
    setState(() => _message = null);
    try {
      await widget.state.installUpdate();
    } on UpdateException catch (error) {
      if (mounted) setState(() => _message = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // 停在这一页时，自动检查也可能查到新版。
    listenable: Listenable.merge([widget.state, widget.state.updateProgress]),
    builder: (context, _) {
      final progress = widget.state.updateProgress.value;
      final release = widget.state.availableUpdate;
      final result = progress == null
          ? _message ?? release?.version ?? ''
          : '$progress%';
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(
          release == null ? '检查更新' : '立即更新',
          style: const TextStyle(fontSize: 15),
        ),
        // 结果, 版本号和进度都放在右边, 行高始终不变.
        trailing: _checking
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: '正在检查',
                ),
              )
            : Text(
                result,
                semanticsLabel: progress == null ? null : '正在下载 $result',
                style: TextStyle(
                  fontSize: 15,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
        onTap: _checking || progress != null
            ? null
            : release == null
            ? _check
            : _install,
      );
    },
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
