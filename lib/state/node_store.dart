// 节点、订阅和选择一起保存。只有通过检查的数据才交给 VPN 控制器。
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

/// 旧数据仍有问题。允许继续编辑，但不能覆盖上次能用的启动配置。
class ConfigNotApplied implements Exception {
  const ConfigNotApplied(this.reason);
  final String reason;
}

/// 下载成功，但删除或恢复备份已经取消了原请求。
class SubscriptionCancelled extends SubscriptionException {
  const SubscriptionCancelled(super.message);
}

class NodeStore {
  NodeStore(this._prefs, this._check, this._changed, this._apply)
    : nodes = [
        for (final row in jsonDecode(_prefs.getString('nodes') ?? '[]') as List)
          Node.fromJson(row as Map<String, dynamic>),
      ],
      subscriptions = [
        for (final row
            in jsonDecode(_prefs.getString('subscriptions') ?? '[]') as List)
          Subscription.fromJson(row as Map<String, dynamic>),
      ],
      _refreshedAt =
          (jsonDecode(_prefs.getString('refreshed_at') ?? '{}') as Map).cast(),
      selected = _prefs.getString('selected') ?? autoTag;

  final SharedPreferences _prefs;
  final Future<void> Function(List<Node>) _check;
  final void Function() _changed;
  final Future<void> Function() _apply;
  List<Node> nodes;
  List<Subscription> subscriptions;
  String selected;

  /// 订阅 id -> 上次刷新成功的毫秒时间戳. 只用于自动刷新, 不进备份.
  final Map<String, int> _refreshedAt;
  final _downloads = <({Uri url, String? id}), Future<int>>{};
  Set<String> get refreshing => {for (final key in _downloads.keys) ?key.id};

  Future<void> _editing = Future.value();
  bool _checked = false;
  String? _problem;
  int _restoreRevision = 0;

  Future<void> select(String id) {
    selected = id;
    _changed();
    return _prefs.setString('selected', id);
  }

  Future<void> importText(String text) {
    final added = parseNodes(text);
    return _edit(() => _save([...nodes, ...added], added));
  }

  Future<void> save(Node node) => _edit(() {
    final index = nodes.indexWhere((other) => other.id == node.id);
    final next = index < 0 ? [...nodes, node] : ([...nodes]..[index] = node);
    return _save(next, [node]);
  });

  Future<void> remove(String id) => _edit(
    () => _save([
      for (final node in nodes)
        if (node.id != id) node,
    ], const []),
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
    final pending = _downloads[key];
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
    _refreshedAt[source.id] = DateTime.now().millisecondsSinceEpoch;
    await _prefs.setString(
      'refreshed_at',
      jsonEncode({
        for (final source in subscriptions) source.id: ?_refreshedAt[source.id],
      }),
    );
    return result.skipped;
  }

  Future<void> removeSubscription(String id) => _edit(
    () => _save(
      [
        for (final node in nodes)
          if (node.subscriptionId != id) node,
      ],
      const [],
      sources: [
        for (final source in subscriptions)
          if (source.id != id) source,
      ],
    ),
  );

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
    final adopted = adoptNodes(subscriptionId: id, old: old, fresh: fresh);
    return _save(
      [
        for (final node in nodes)
          if (node.subscriptionId != id) node,
        ...adopted,
      ],
      adopted,
      sources: add == null ? null : [...subscriptions, add],
    );
  }

  // 首次校验与节点修改按顺序进行，两个测速请求不会同时检查同一份旧配置。
  Future<T> _inOrder<T>(Future<T> Function() action) async {
    final previous = _editing;
    final done = Completer<void>();
    _editing = done.future;
    try {
      await previous;
      return await action();
    } finally {
      done.complete();
    }
  }

  Future<void> _edit(Future<bool> Function() write) async {
    if (await _inOrder(write)) await _apply();
  }

  /// 一次性替换已校验的备份，复用编辑队列，避免旧下载覆盖刚恢复的节点。
  Future<void> restore(Backup backup, Future<void> Function() settings) =>
      _edit(() async {
        await settings();
        _restoreRevision++;
        _downloads.clear();
        return _persist(
          backup.nodes,
          sources: backup.subscriptions,
          selection: backup.selected,
        );
      });

  Future<bool> _save(
    List<Node> next,
    List<Node> input, {
    List<Subscription>? sources,
  }) async {
    String? problem;
    if (next.isNotEmpty) {
      try {
        await _check(next);
      } on FormatException catch (error) {
        // 整份失败时才单独核对新输入，避免一个旧坏节点阻止用户修复其余节点。
        if (input.length == next.length) rethrow;
        if (input.isNotEmpty) await _check(input);
        problem = error.message;
      }
    }
    return _persist(next, sources: sources, problem: problem);
  }

  Future<bool> _persist(
    List<Node> next, {
    List<Subscription>? sources,
    String? selection,
    String? problem,
  }) async {
    _checked = true;
    _problem = problem;
    nodes = next;
    if (sources != null) subscriptions = sources;
    final previous = selected;
    selected =
        selection ??
        (nodes.any((node) => node.id == previous) ? previous : autoTag);
    if (sources != null) {
      await _prefs.setString('subscriptions', jsonEncode(sources));
    }
    if (previous != selected) await _prefs.setString('selected', selected);
    await _prefs.setString('nodes', jsonEncode(nodes));
    return true;
  }

  Future<void> ensureApplicable() => _inOrder(() async {
    // 从本机加载的旧数据，首次实际使用时检查。
    if (!_checked && nodes.isNotEmpty) {
      try {
        await _check(nodes);
      } on FormatException catch (error) {
        _problem = error.message;
      }
      _checked = true;
    }
    if (_problem case final reason?) throw ConfigNotApplied(reason);
  });
}
