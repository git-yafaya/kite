// 通用页: 自动连接, 从最近任务隐藏, 添加控制中心开关, 导出和恢复备份.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'card_group.dart';
import 'dialogs.dart';
import 'messages.dart';
import 'page_parts.dart';

class GeneralPage extends StatelessWidget {
  const GeneralPage({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('通用')),
    body: ListenableBuilder(
      listenable: state,
      builder: (context, _) => ListView(
        padding: tabPadding(context),
        children: [
          CardGroup(
            children: [
              SwitchListTile(
                title: const Text('开机后自动连接'),
                value: state.connectOnBoot,
                onChanged: state.setConnectOnBoot,
              ),
              SwitchListTile(
                title: const Text('打开 Kite 时自动连接'),
                value: state.connectOnLaunch,
                onChanged: state.setConnectOnLaunch,
              ),
              SwitchListTile(
                title: const Text('从最近任务中隐藏'),
                value: state.hiddenFromRecents,
                onChanged: state.setHiddenFromRecents,
              ),
            ],
          ),
          const SizedBox(height: 12),
          CardGroup(
            children: [
              ListTile(
                title: const Text('添加控制中心开关'),
                trailing: const Icon(Icons.add_rounded),
                onTap: () => showTileResult(
                  ScaffoldMessenger.of(context),
                  state.addTile(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CardGroup(
            children: [
              ListTile(
                title: const Text('导出备份'),
                onTap: () => _export(context),
              ),
              ListTile(
                title: const Text('恢复备份'),
                onTap: () => _restore(context),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _export(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmExport(context)) return;
    await showExportResult(messenger, state.exportBackup());
  }

  Future<void> _restore(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final backup = await readBackup(messenger, state.pickBackup());
    if (backup == null || !context.mounted) return;
    if (!await confirmRestore(context, backup)) return;
    await showRestoreResult(messenger, state.restoreBackup(backup));
  }
}
