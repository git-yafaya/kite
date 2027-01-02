// 日志页: 实时显示内核日志, 支持关键词搜索、告警徽章与滚动暂停回顶提示. 只在页面打开且已连接时读取.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'connected_stream.dart';
import 'messages.dart';
import 'page_parts.dart';
import 'row_card.dart';
import 'search_field.dart';
import 'sliding_selector.dart';
import 'theme.dart';

/// 只留最近的这些条, 更早的丢掉.
const logLimit = 500;

typedef _Entry = ({DateTime time, LogLevel level, String message});

String _clock(DateTime time) => time.toString().substring(11, 19);

String _levelName(LogLevel level) => switch (level) {
  LogLevel.info => '信息',
  LogLevel.warn => '警告',
  LogLevel.error => '错误',
};

class LogPage extends StatefulWidget {
  const LogPage({super.key, required this.state});

  final AppState state;

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage>
    with ConnectedStream<LogPage, LogEntry> {
  final _scroll = ScrollController();
  final _entries = <_Entry>[];

  /// 往下翻时定格的内容, 免得新日志把正在看的顶走; 回到顶部后为 null.
  List<_Entry>? _held;
  LogLevel _minLevel = LogLevel.info;
  String _query = '';

  @override
  AppState get source => widget.state;

  @override
  Stream<LogEntry> open() => widget.state.logs();

  @override
  void onData(LogEntry log) {
    _entries.insert(0, (
      time: DateTime.now(),
      level: log.level,
      message: log.message,
    ));
    if (_entries.length > logLimit) _entries.removeLast();
  }

  @override
  void onDisconnected() => _held = null;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_holdWhileScrolled);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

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

  void _setQuery(String value) {
    setState(() {
      _query = value;
      _held = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _resumeLatest() {
    HapticFeedback.lightImpact();
    setState(() => _held = null);
    if (!_scroll.hasClients) return;
    final duration = motionDuration(context);
    if (duration == Duration.zero) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: duration, curve: motionCurve);
    }
  }

  /// 只复制当前筛选出来的, 按时间先后排, 方便从头读.
  void _copy(List<_Entry> entries) => copyLogs(
    ScaffoldMessenger.of(context),
    [
      for (final entry in entries.reversed)
        '${_clock(entry.time)} ${_levelName(entry.level)} ${entry.message}',
    ].join('\n'),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    final sourceEntries = _held ?? _entries;
    final levelMatched = [
      for (final entry in sourceEntries)
        if (entry.level.index >= _minLevel.index) entry,
    ];
    final visible = query.isEmpty
        ? levelMatched
        : [
            for (final entry in levelMatched)
              if (entry.message.toLowerCase().contains(query) ||
                  _levelName(entry.level).contains(query))
                entry,
          ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('日志'),
        actions: [
          IconButton(
            tooltip: '复制日志',
            onPressed: visible.isEmpty ? null : () => _copy(visible),
            icon: const Icon(Icons.content_copy_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              children: [
                SlidingSelector(
                  color: colors.surfaceContainer,
                  options: const {
                    LogLevel.info: '全部',
                    LogLevel.warn: '警告和错误',
                    LogLevel.error: '仅错误',
                  },
                  value: _minLevel,
                  onChanged: _setMinLevel,
                ),
                const SizedBox(height: 12),
                SearchField(
                  hint: '搜索日志关键词',
                  onChanged: _setQuery,
                ),
              ],
            ),
          ),
          Expanded(
            child: ScrollCardViewport(
              child: Stack(
                children: [
                  visible.isEmpty
                      ? EmptyText(
                          !connected && _entries.isEmpty
                              ? '连接后可查看日志'
                              : query.isNotEmpty && levelMatched.isNotEmpty
                              ? '没有符合的日志'
                              : '暂无日志',
                        )
                      : _list(visible),
                  if (_held != null && visible.isNotEmpty)
                    Positioned(
                      top: 0,
                      left: 16,
                      right: 16,
                      height: 44,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                colors.surfaceContainer,
                                colors.surfaceContainer.withValues(alpha: 0.86),
                                colors.surfaceContainer.withValues(alpha: 0),
                              ],
                              stops: const [0, 0.55, 1],
                            ),
                          ),
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: motionDuration(context),
                      switchInCurve: motionCurve,
                      child: _held != null
                          ? Padding(
                              key: const ValueKey('held-banner'),
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                              child: _PausedScrollBanner(onTap: _resumeLatest),
                            )
                          : const SizedBox.shrink(key: ValueKey('live-banner')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(List<_Entry> entries) => CustomScrollView(
    controller: _scroll,
    slivers: [
      SliverCard(
        padding: const EdgeInsets.symmetric(vertical: 8),
        sliver: SliverList.builder(
          itemCount: entries.length,
          itemBuilder: (_, index) => _LogRow(entries[index]),
        ),
      ),
      const SliverBottomGap(),
    ],
  );
}

class _PausedScrollBanner extends StatelessWidget {
  const _PausedScrollBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Material(
      color: colors.surfaceContainer,
      shape: StadiumBorder(
        side: BorderSide(color: colors.primary.withValues(alpha: 0.35)),
      ),
      elevation: 4,
      shadowColor: colors.shadow.withValues(alpha: dark ? 0.5 : 0.18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.vertical_align_top_rounded,
                size: 16,
                color: colors.primary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '已暂停滚动 · 点此回到最新',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow(this.entry);

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = context.kiteColors;
    final dark = colors.brightness == Brightness.dark;
    final levelBadge = switch (entry.level) {
      LogLevel.info => Text(
        '信息',
        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
      ),
      LogLevel.warn => _LevelPill(
        label: '警告',
        color: palette.delayMedium,
        dark: dark,
      ),
      LogLevel.error => _LevelPill(
        label: '错误',
        color: colors.error,
        dark: dark,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                _clock(entry.time),
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              levelBadge,
            ],
          ),
          const SizedBox(height: 3),
          Text(
            entry.message,
            style: const TextStyle(fontSize: 14, height: 20 / 14),
          ),
        ],
      ),
    );
  }
}

class _LevelPill extends StatelessWidget {
  const _LevelPill({
    required this.label,
    required this.color,
    required this.dark,
  });

  final String label;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: dark ? 0.18 : 0.12),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: color.withValues(alpha: dark ? 0.30 : 0.22)),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        height: 1.2,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );
}
