// 节点编辑页: Hysteria2 用表单, 其他协议直接改 JSON.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../config/hysteria2.dart';
import '../config/node.dart';
import '../state/app_state.dart';
import 'card_group.dart';
import 'dialogs.dart';
import 'messages.dart';
import 'sliding_selector.dart';
import 'soft_card.dart';

class NodePage extends StatefulWidget {
  const NodePage({super.key, required this.state, this.node});

  final AppState state;

  /// 为 null 表示新建.
  final Node? node;

  @override
  State<NodePage> createState() => _NodePageState();
}

class _NodePageState extends State<NodePage> {
  late final Map<String, dynamic> _outbound =
      widget.node?.outbound ?? const {'type': 'hysteria2'};
  late final bool _isHysteria2 = _outbound['type'] == 'hysteria2';
  late final Hysteria2Fields _initial = _isHysteria2
      ? Hysteria2Fields.fromOutbound(_outbound)
      : const Hysteria2Fields();

  late final _name = TextEditingController(text: widget.node?.name);
  late final _server = TextEditingController(text: _initial.server);
  late final _ports = TextEditingController(text: _initial.ports);
  late final _password = TextEditingController(text: _initial.password);
  late final _sni = TextEditingController(text: _initial.sni);
  late final _obfsPassword = TextEditingController(text: _initial.obfsPassword);
  late final _minPacket = TextEditingController(text: _initial.minPacketSize);
  late final _maxPacket = TextEditingController(text: _initial.maxPacketSize);
  late final _json = TextEditingController(
    text: const JsonEncoder.withIndent('  ').convert(_outbound),
  );
  late bool _insecure = _initial.insecure;
  late Obfs _obfs = _initial.obfs;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _server,
      _ports,
      _password,
      _sni,
      _obfsPassword,
      _minPacket,
      _maxPacket,
      _json,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _readOutbound() {
    if (!_isHysteria2) {
      final Object? json = jsonDecode(_json.text);
      if (json is! Map<String, dynamic> || json['type'] is! String) {
        throw const FormatException('出站缺少 type 字段');
      }
      return json;
    }
    return Hysteria2Fields(
      server: _server.text.trim(),
      ports: _ports.text.trim(),
      password: _password.text,
      sni: _sni.text.trim(),
      insecure: _insecure,
      obfs: _obfs,
      obfsPassword: _obfsPassword.text,
      minPacketSize: _minPacket.text.trim(),
      maxPacketSize: _maxPacket.text.trim(),
    ).applyTo(_outbound);
  }

  Future<void> _save() async {
    final Map<String, dynamic> outbound;
    try {
      outbound = _readOutbound();
    } on FormatException catch (error) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    final typedName = _name.text.trim();
    final name = typedName.isEmpty
        ? '${outbound['server'] ?? outbound['type']}'
        : typedName;
    final id = widget.node?.id;
    final node = id == null
        ? Node.create(name: name, outbound: outbound)
        : Node(id: id, name: name, outbound: outbound);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    await showVpnError(messenger, widget.state.saveNode(node));
  }

  Future<void> _delete(Node node) async {
    if (!await confirmDelete(context, node.name) || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    await showVpnError(messenger, widget.state.removeNode(node.id));
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    return Scaffold(
      appBar: AppBar(
        title: Text(node == null ? '新建节点' : '编辑节点'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            CardGroup(children: [_Field('名称', _name)]),
            const SizedBox(height: 12),
            if (_isHysteria2)
              ..._hysteria2Fields()
            else
              CardGroup(children: [_Field('JSON', _json, maxLines: null)]),
            const SizedBox(height: 12),
            if (node != null)
              TextButton(
                onPressed: () => _delete(node),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('删除节点'),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _hysteria2Fields() => [
    CardGroup(
      children: [
        _Field('服务器地址', _server, keyboardType: TextInputType.url),
        _Field('端口', _ports, hint: '443 或 443,5000-6000'),
        _Field('密码', _password),
        _Field('SNI', _sni, keyboardType: TextInputType.url),
        SwitchListTile(
          title: const Text('跳过证书验证'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          value: _insecure,
          onChanged: (value) => setState(() => _insecure = value),
        ),
      ],
    ),
    const SizedBox(height: 12),
    SoftCard(
      child: Column(
        children: [
          const CardHeader(icon: Icons.blur_on_rounded, label: '混淆'),
          const SizedBox(height: 14),
          SlidingSelector(
            options: const {
              Obfs.none: '无',
              Obfs.salamander: 'Salamander',
              Obfs.gecko: 'Gecko',
            },
            value: _obfs,
            onChanged: (value) => setState(() => _obfs = value),
          ),
        ],
      ),
    ),
    if (_obfs != Obfs.none) ...[
      const SizedBox(height: 12),
      CardGroup(
        children: [
          _Field('混淆密码', _obfsPassword),
          if (_obfs == Obfs.gecko) ...[
            _Field(
              '最小包大小',
              _minPacket,
              hint: '512',
              keyboardType: TextInputType.number,
            ),
            _Field(
              '最大包大小',
              _maxPacket,
              hint: '1200',
              keyboardType: TextInputType.number,
            ),
          ],
        ],
      ),
    ],
  ];
}

/// 卡片里的一行输入: 标签在上, 内容在下, 聚焦时整行加深.
class _Field extends StatelessWidget {
  const _Field(
    this.label,
    this.controller, {
    this.hint,
    this.keyboardType,
    this.maxLines = 1,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        // 输入框自带 4 的内缩, 加起来和其他行的 16 对齐.
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        fillColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? colors.surfaceContainerHigh
              : colors.surfaceContainer,
        ),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
  }
}
