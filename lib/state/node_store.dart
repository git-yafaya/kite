// 节点、订阅和选择一起保存。新内容通过检查才保存，所以存下来的总能直接用。
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/backup.dart';
import '../config/node.dart';
import '../config/node_parser.dart';
import '../config/singbox_config.dart';
import '../config/subscription.dart';
import '../core/subscription_client.dart';
import 'daily.dart';

/// 下载成功，但删除或恢复备份已经取消了原请求。
class SubscriptionCancelled extends SubscriptionException {
  const SubscriptionCancelled(super.message);
}

class NodeStore {
  NodeStore(this._prefs, this._check, this._changed, this._apply)
    : subscriptions = [
        for (final row
            in jsonDecode(_prefs.getString('subscriptions') ?? '[]') as List)
          Subscription.fromJson(row as Map<String, dynamic>),
      ],
      _refreshedAt =
          (jsonDecode(_prefs.getString('refreshed_at') ?? '{}') as Map).cast(),
      selected = _prefs.getString('selected') ?? autoTag {
    _setNodes([
      for (final row in jsonDecode(_prefs.getString('nodes') ?? '[]') as List)
        Node.fromJson(row as Map<String, dynamic>),
    ]);
    if (selected != autoTag && !_byId.containsKey(selected)) {
      selected = autoTag;
    }
  }

  final SharedPreferences _prefs;
  final Future<void> Function(List<Node>) _check;
  final void Function() _changed;
  final Future<void> Function() _apply;
  late List<Node> _nodes;
  late Map<String, Node> _byId;
  List<Node> get nodes => _nodes;
  List<Subscription> subscriptions;
  String selected;

  /// 按节点 id 做 O(1) 查找; [id] 为 null 或不存在时返回 null.
  Node? byId(String? id) => id == null ? null : _byId[id];

  void _setNodes(List<Node> next) {
    _nodes = List.unmodifiable(next);
    _byId = {for (final node in _nodes) node.id: node};
  }

  /// 订阅 id -> 上次刷新成功的毫秒时间戳. 只用于自动刷新, 不进备份.
  final Map<String, int> _refreshedAt;
  final _downloads = <({Uri url, String? id}), Future<int>>{};
  Set<String> get refreshing => {for (final key in _downloads.keys) ?key.id};

  Future<void> _editing = Future.value();
  int _restoreRevision = 0;

  Future<void> select(String id) {
    final next = id == autoTag || _byId.containsKey(id) ? id : autoTag;
    selected = next;
    _changed();
    return _prefs.setString('selected', next);
  }

  Future<void> importText(String text) {
    final added = parseNodes(text);
    return _edit(() => _save([...nodes, ...added]));
  }

  Future<void> save(Node node) => _edit(() {
    if (!_byId.containsKey(node.id)) return _save([..._nodes, node]);
    return _save([
      for (final other in _nodes) other.id == node.id ? node : other,
    ]);
  });

  Future<void> remove(String id) => _edit(
    () => _persist([
      for (final node in nodes)
        if (node.id != id) node,
    ]),
  );

  Future<int> addSubscription(Uri url) {
    final existing = subscriptions.where((s) => s.url == url).firstOrNull;
    return _request(url, existing);
  }

  Future<int> refresh(Subscription source) => _request(source.url, source);

  /// 刷新满一天没更新过的订阅. 下载失败或内容有误时保留原节点, 下次再试.
  Future<void> refreshDue() => Future.wait([
    for (final source in subscriptions)
      if (dueDaily(_refreshedAt[source.id])) _refreshQuietly(source),
  ]);

  Future<void> _refreshQuietly(Subscription source) async {
    try {
      await refresh(source);
    } on SubscriptionException {
      // 用户没有主动操作，不打扰。手动刷新会显示原因。
    } on FormatException {
      // 同上。
    }
  }

  // 关闭弹窗不会中断下载。再次导入同一个地址、或刷新同一张卡时共用结果。
  Future<int> _request(Uri url, Subscription? existing) {
    final key = (url: url, id: existing?.id);
    final pending =
        _downloads[key] ??
        (existing != null ? _downloads[(url: url, id: null)] : null);
    if (pending != null) return pending;
    final revision = _restoreRevision;
    final task = _download(url, existing, revision).whenComplete(() {
      if (revision != _restoreRevision) return;
      _downloads.remove(key);
      if (existing != null) _changed();
    });
    _downloads[key] = task;
    if (existing != null) _changed();
    return task;
  }

  Future<int> _download(Uri url, Subscription? existing, int revision) async {
    if (!validSubscriptionPort(url)) {
      throw const SubscriptionException('订阅端口应在 1 到 65535 之间');
    }
    final result = parseSubscription(await fetchSubscription(url));
    final source = existing ?? Subscription.create(url);
    await _edit(
      () => _replace(
        source.id,
        result.nodes,
        revision,
        add: existing == null ? source : null,
      ),
    );
    if (revision == _restoreRevision &&
        subscriptions.any((item) => item.id == source.id)) {
      _refreshedAt[source.id] = DateTime.now().millisecondsSinceEpoch;
      await _persistRefreshedAt();
    }
    return result.skipped;
  }

  Future<void> _persistRefreshedAt() => _prefs.setString(
    'refreshed_at',
    jsonEncode({
      for (final source in subscriptions) source.id: ?_refreshedAt[source.id],
    }),
  );

  Future<void> removeSubscription(String id) => _edit(() async {
    final removedTimestamp = _refreshedAt.remove(id) != null;
    final changed = await _persist(
      [
        for (final node in nodes)
          if (node.subscriptionId != id) node,
      ],
      sources: [
        for (final source in subscriptions)
          if (source.id != id) source,
      ],
    );
    if (removedTimestamp) await _persistRefreshedAt();
    return changed;
  });

  Future<bool> _replace(
    String id,
    List<Node> fresh,
    int revision, {
    Subscription? add,
  }) async {
    if (revision != _restoreRevision) {
      throw const SubscriptionCancelled('已恢复备份，旧的订阅请求已取消');
    }
    // 删除和刷新可能交错。同一网址重新添加后已是另一个订阅。
    if (add == null && !subscriptions.any((source) => source.id == id)) {
      throw const SubscriptionCancelled('订阅已删除，本次刷新已取消');
    }
    final old = nodes.where((node) => node.subscriptionId == id).toList();
    if (sameSubscriptionNodes(old, fresh)) return false;
    return _save([
      for (final node in nodes)
        if (node.subscriptionId != id) node,
      ...adoptNodes(subscriptionId: id, old: old, fresh: fresh),
    ], sources: add == null ? null : [...subscriptions, add]);
  }

  // 逐个修改，后一次基于前一次的结果。
  Future<void> _edit(Future<bool> Function() write) async {
    final previous = _editing;
    final done = Completer<void>();
    _editing = done.future;
    final bool changed;
    try {
      await previous;
      changed = await write();
    } finally {
      done.complete();
    }
    if (changed) await _apply();
  }

  /// 一次性替换已校验的备份，复用编辑队列，避免旧下载覆盖刚恢复的节点。
  Future<void> restore(Backup backup, Future<void> Function() settings) =>
      _edit(() async {
        await settings();
        _restoreRevision++;
        _downloads.clear();
        final keptIds = {for (final s in backup.subscriptions) s.id};
        _refreshedAt.removeWhere((id, _) => !keptIds.contains(id));
        final changed = await _persist(
          backup.nodes,
          sources: backup.subscriptions,
          selection: backup.selected,
        );
        if (_prefs.containsKey('refreshed_at')) await _persistRefreshedAt();
        return changed;
      });

  Future<bool> _save(List<Node> next, {List<Subscription>? sources}) async {
    await _check(next);
    return _persist(next, sources: sources);
  }

  Future<bool> _persist(
    List<Node> next, {
    List<Subscription>? sources,
    String? selection,
  }) async {
    _setNodes(next);
    if (sources != null) subscriptions = sources;
    final previous = selected;
    selected = selection ?? (_byId.containsKey(previous) ? previous : autoTag);
    if (sources != null) {
      await _prefs.setString('subscriptions', jsonEncode(sources));
    }
    if (previous != selected) await _prefs.setString('selected', selected);
    await _prefs.setString('nodes', jsonEncode(_nodes));
    return true;
  }
}
