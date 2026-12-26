// 日志页: 实时显示内核日志, 最新的在最上面. 只在页面打开且已连接时读取.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'sliding_selector.dart';
import 'theme.dart';

/// 只留最近的这些条, 更早的丢掉.
const logLimit = 500;

typedef _Entry = ({DateTime time, LogLevel level, String message});

class LogPage extends StatefulWidget {
  const LogPage({super.key, required this.state});

  final AppState state;

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  final _scroll = ScrollController();
  final _entries = <_Entry>[];

  /// 往下翻时定格的内容, 免得新日志把正在看的顶走; 回到顶部后为 null.
  List<_Entry>? _held;
  LogLevel _minLevel = LogLevel.info;
  StreamSubscription<LogEntry>? _subscription;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_holdWhileScrolled);
    widget.state.addListener(_followStatus);
    _followStatus();
  }

  @override
  void dispose() {
    widget.state.removeListener(_followStatus);
    _subscription?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _followStatus() {
    final connected = widget.state.status == VpnStatus.started;
    if (connected == (_subscription != null)) return;
    setState(() {
      if (connected) {
        _subscription = widget.state.logs().listen(_add);
      } else {
        _subscription!.cancel();
        _subscription = null;
      }
    });
  }

  void _add(LogEntry log) => setState(() {
    _entries.insert(0, (
      time: DateTime.now(),
      level: log.level,
      message: log.message,
    ));
    if (_entries.length > logLimit) _entries.removeLast();
  });

  void _holdWhileScrolled() {
    final scrolled = _scroll.offset > 0;
    if (scrolled == (_held != null)) return;
    setState(() => _held = scrolled ? [..._entries] : null);
  }

  void _setMinLevel(LogLevel level) {
    setState(() {
      _minLevel = level;
      _held = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final visible = [
      for (final entry in _held ?? _entries)
        if (entry.level.index >= _minLevel.index) entry,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('日志')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SlidingSelector(
              color: colors.surfaceContainer,
              options: const {
                LogLevel.info: '全部',
                LogLevel.warn: '警告和错误',
                LogLevel.error: '仅错误',
              },
              value: _minLevel,
              onChanged: _setMinLevel,
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      _subscription == null ? '连接后可查看日志' : '暂无日志',
                      style: TextStyle(
                        fontSize: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                : _list(visible),
          ),
        ],
      ),
    );
  }

  Widget _list(List<_Entry> entries) => CustomScrollView(
    controller: _scroll,
    slivers: [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        sliver: DecoratedSliver(
          decoration: ShapeDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(cardRadius),
            ),
          ),
          sliver: SliverPadding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            sliver: SliverList.builder(
              itemCount: entries.length,
              itemBuilder: (_, index) => _LogRow(entries[index]),
            ),
          ),
        ),
      ),
    ],
  );
}

class _LogRow extends StatelessWidget {
  const _LogRow(this.entry);

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    String two(int value) => value.toString().padLeft(2, '0');
    final time = entry.time;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              text:
                  '${two(time.hour)}:${two(time.minute)}:${two(time.second)}  ',
              children: [
                TextSpan(
                  text: switch (entry.level) {
                    LogLevel.info => '信息',
                    LogLevel.warn => '警告',
                    LogLevel.error => '错误',
                  },
                  style: switch (entry.level) {
                    LogLevel.info => null,
                    LogLevel.warn => TextStyle(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    LogLevel.error => TextStyle(
                      color: colors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  },
                ),
              ],
            ),
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text(entry.message, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }
}
