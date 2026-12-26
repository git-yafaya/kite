// 居中弹窗: 淡入加轻微放大, 点外面或返回键关闭.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/subscription.dart';
import '../state/app_state.dart';
import 'messages.dart';
import 'theme.dart';

Future<T?> _showCentered<T>(BuildContext context, Widget dialog) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: Colors.black38,
      transitionDuration: motionDuration(context),
      pageBuilder: (_, _, _) => dialog,
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: 0.96, end: 1.0).animate(animation),
          child: child,
        ),
      ),
    );

enum ImportResult { imported, manual }

/// 返回 [ImportResult.manual] 表示用户想手动填写.
Future<ImportResult?> showImportDialog(BuildContext context, AppState state) =>
    _showCentered(context, _ImportDialog(state));

Future<bool> confirmDelete(BuildContext context, String name) async {
  final confirmed = await _showCentered<bool>(
    context,
    Builder(
      builder: (context) => AlertDialog(
        title: Text('删除「$name」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    ),
  );
  return confirmed ?? false;
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(this.state);

  final AppState state;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _downloading = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final url = parseSubscriptionUrl(_controller.text);
    if (url != null) return _addSubscription(url);
    try {
      final done = widget.state.importText(_controller.text);
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, ImportResult.imported);
      await showVpnError(messenger, done);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  /// 下载成功才关弹窗, 失败时留在原处方便改地址.
  Future<void> _addSubscription(Uri url) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _downloading = true;
      _error = null;
    });
    final adding = widget.state.addSubscription(url);
    String? error;
    try {
      await adding;
    } on SubscriptionException catch (e) {
      error = e.message;
    } on FormatException catch (e) {
      error = e.message;
    } on PlatformException {
      // 节点已经存好, 只是重新连接失败, 交给下面统一提示.
    }
    if (mounted) {
      if (error != null) {
        setState(() {
          _downloading = false;
          _error = error;
        });
        return;
      }
      Navigator.pop(context, ImportResult.imported);
    }
    await showSubscriptionResult(messenger, adding);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加节点'),
    content: SizedBox(
      width: 400,
      child: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 4,
        maxLines: 8,
        autocorrect: false,
        enabled: !_downloading,
        decoration: InputDecoration(
          hintText: '分享链接、订阅地址或 sing-box JSON',
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _downloading
            ? null
            : () => Navigator.pop(context, ImportResult.manual),
        child: const Text('手动填写'),
      ),
      FilledButton(
        onPressed: _downloading ? null : _import,
        child: Text(_downloading ? '正在下载' : '导入'),
      ),
    ],
  );
}
