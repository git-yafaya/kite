// 居中弹窗: 淡入加轻微放大, 点外面或返回键关闭.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config/singbox_config.dart';
import '../config/site_rule.dart';
import '../config/subscription.dart';
import '../state/app_state.dart';
import 'messages.dart';
import 'sliding_selector.dart';
import 'theme.dart';

Future<T?> _showCentered<T>(BuildContext context, Widget dialog) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: Theme.of(context).dialogTheme.barrierColor!,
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

/// [rule] 为 null 时是新增.
Future<void> showRuleDialog(
  BuildContext context,
  AppState state, [
  SiteRule? rule,
]) => _showCentered(context, _RuleDialog(state, old: rule, initial: rule));

/// 从流量去向打开: 已有规则就编辑它, 没有就填好网址, 去向默认选另一个.
Future<void> showFlowRuleDialog(
  BuildContext context,
  AppState state,
  SiteFlow flow,
) {
  final draft = SiteRule(site: flow.site, direct: flow.direct == null);
  final old = state.siteRules.where(draft.sameSite).firstOrNull;
  return _showCentered(
    context,
    _RuleDialog(state, old: old, initial: old ?? draft, notify: true),
  );
}

Future<bool> confirmDelete(BuildContext context, String name) =>
    _confirm(context, title: '删除「$name」？', action: '删除', danger: true);

Future<bool> confirmExport(BuildContext context) => _confirm(
  context,
  title: '导出备份',
  text: '备份中有节点密码和订阅地址，请勿分享给他人。',
  action: '导出',
);

Future<bool> confirmRestore(BuildContext context, Backup backup) => _confirm(
  context,
  title: '恢复备份？',
  text:
      '备份中有 ${backup.nodes.length} 个节点、${backup.siteRules.length} 条规则。'
      '恢复后会替换当前的节点、规则和设置。',
  action: '恢复',
);

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String action,
  String? text,
  bool danger = false,
}) async {
  final confirmed = await _showCentered<bool>(
    context,
    Builder(
      builder: (context) => AlertDialog(
        title: Text(title),
        content: text == null ? null : Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: danger
                ? TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  )
                : null,
            child: Text(action),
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
  String? _busy;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final Uri? url;
    try {
      url = parseSubscriptionUrl(_controller.text);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    if (url != null) return _addSubscription(url);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = '正在检查';
      _error = null;
    });
    try {
      await showVpnError(messenger, widget.state.importText(_controller.text));
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, ImportResult.imported);
      }
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = error.message;
      });
    }
  }

  /// 下载成功才关弹窗, 失败时留在原处方便改地址.
  Future<void> _addSubscription(Uri url) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = '正在下载';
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
    } on ConfigNotApplied {
      // 旧节点还需修复，订阅已保存。
    }
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      if (error != null) {
        setState(() {
          _busy = null;
          _error = error;
        });
        return;
      }
      Navigator.pop(context, ImportResult.imported);
    }
    await showSubscriptionResult(messenger, adding);
  }

  @override
  Widget build(BuildContext context) => _FormDialog(
    title: '添加订阅或节点',
    input: TextField(
      controller: _controller,
      autofocus: true,
      minLines: 2,
      maxLines: 6,
      autocorrect: false,
      enabled: _busy == null,
      decoration: _inputDecoration(
        context,
        hint: '粘贴订阅地址、分享链接或 JSON',
        failed: _error != null,
      ),
    ),
    error: _error,
    action: _busy ?? '导入',
    onAction: _busy != null ? null : _import,
    secondary: TextButton(
      onPressed: _busy != null
          ? null
          : () => Navigator.pop(context, ImportResult.manual),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
        textStyle: _secondaryText,
      ),
      child: const Text('手动填写'),
    ),
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog(this.state, {this.old, this.initial, this.notify = false});

  final AppState state;

  /// 正在编辑的规则, 新建时为 null.
  final SiteRule? old;
  final SiteRule? initial;

  /// 打开弹窗的页面看不到规则列表时, 用底部提示告诉用户结果.
  final bool notify;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final _controller = TextEditingController(text: widget.initial?.site);
  late bool _direct = widget.initial?.direct ?? false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final String site;
    try {
      site = parseSite(_controller.text);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    _close(
      widget.state.saveSiteRule(
        SiteRule(site: site, direct: _direct),
        old: widget.old,
      ),
      widget.state.mode == RouteMode.rule ? '规则已保存' : '规则已保存，仅在规则模式下生效',
    );
  }

  void _close(Future<void> saving, String done) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    showVpnError(messenger, saving, done: widget.notify ? done : null);
  }

  @override
  Widget build(BuildContext context) => _FormDialog(
    title: widget.old == null ? '添加规则' : '编辑规则',
    input: TextField(
      controller: _controller,
      autofocus: widget.initial == null,
      autocorrect: false,
      keyboardType: TextInputType.url,
      onSubmitted: (_) => _save(),
      decoration: _inputDecoration(
        context,
        hint: '网址或 IP',
        failed: _error != null,
      ),
    ),
    error: _error,
    options: SlidingSelector(
      options: const {false: '代理', true: '直连'},
      value: _direct,
      onChanged: (direct) => setState(() => _direct = direct),
    ),
    action: '保存',
    onAction: _save,
    secondary: switch (widget.old) {
      null => null,
      final rule => TextButton(
        onPressed: () => _close(widget.state.removeSiteRule(rule), '规则已删除'),
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
          textStyle: _secondaryText,
        ),
        child: const Text('删除'),
      ),
    },
  );
}

const _secondaryText = TextStyle(fontSize: 15, fontWeight: FontWeight.w500);

/// 平时没有边框, 聚焦时加一圈细的, 填错时变红.
InputDecoration _inputDecoration(
  BuildContext context, {
  required String hint,
  required bool failed,
}) {
  final colors = Theme.of(context).colorScheme;
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(controlRadius),
    borderSide: BorderSide(color: failed ? colors.error : color),
  );
  return InputDecoration(
    hintText: hint,
    contentPadding: const EdgeInsets.all(16),
    enabledBorder: border(Colors.transparent),
    disabledBorder: border(Colors.transparent),
    focusedBorder: border(colors.outline),
  );
}

/// 从上到下一列: 标题, 输入框, 出错原因, 选项, 通栏主按钮, 次要操作.
class _FormDialog extends StatelessWidget {
  const _FormDialog({
    required this.title,
    required this.input,
    required this.error,
    required this.action,
    required this.onAction,
    this.options,
    this.secondary,
  });

  static const _maxWidth = 400.0;

  final String title;
  final Widget input;
  final String? error;
  final Widget? options;
  final String action;
  final VoidCallback? onAction;
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 24, 20, secondary == null ? 20 : 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(title, style: theme.dialogTheme.titleTextStyle),
              ),
              const SizedBox(height: 16),
              input,
              if (error case final error?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ),
              if (options case final options?) ...[
                const SizedBox(height: 12),
                options,
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(wideButtonHeight),
                ),
                child: Text(action),
              ),
              if (secondary case final secondary?) ...[
                const SizedBox(height: 4),
                secondary,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
