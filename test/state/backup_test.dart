import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late MockStreamHandlerEventSink events;
  Uint8List? file;
  String? name;
  bool cancelSave = false;
  bool reject = false;
  const remote = 'https://sub.example/feed?token=fixture';
  Map<String, Object> source() => {
    'clash_secret': 'only-on-source',
    'nodes': jsonEncode([
      {
        'id': 'one',
        'name': 'JP',
        'subscription': 'sub',
        'outbound': {
          'type': 'hysteria2',
          'server': 'node.example',
          'server_port': 443,
          'password': 'sample-only',
          'tls': {'enabled': true},
        },
      },
    ]),
    'subscriptions': jsonEncode([
      {'url': remote, 'id': 'sub'},
    ]),
    'selected': 'one',
    'mode': 'global',
    'app_scope': 'include',
    'scoped_apps': <String>['com.example.app'],
    'site_rules': jsonEncode([
      {'site': 'example.com', 'direct': true},
    ]),
    'block_ads': true,
    'appearance': 'dark',
    'connect_on_boot': true,
    'connect_on_launch': true,
    'hidden_from_recents': true,
  };
  Future<AppState> load(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    final state = await AppState.load();
    await pumpEventQueue();
    addTearDown(state.dispose);
    return state;
  }

  setUp(() {
    file = null;
    name = null;
    cancelSave = false;
    reject = false;
    calls.clear();
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
          sink.success('stopped');
        },
      ),
    );
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'checkConfig' && reject) {
        throw PlatformException(
          code: 'INVALID_CONFIG',
          message: 'initialize outbound[2]: TLS required',
        );
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('kite/system'), (
      c,
    ) async {
      calls.add(c);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('kite/backup'), (
      c,
    ) async {
      if (c.method == 'pick') return file;
      expect(c.method, 'save');
      if (cancelSave) return false;
      name = c.arguments['name'] as String;
      file = c.arguments['bytes'] as Uint8List;
      return true;
    });
  });

  test('存量坏节点未修复前不导出无法使用的备份', () async {
    final s = await load(source());
    reject = true;
    await expectLater(
      s.exportBackup(),
      throwsA(
        isA<ConfigNotApplied>().having(
          (e) => e.reason,
          '指出出错节点',
          contains('JP'),
        ),
      ),
    );
    expect(file, isNull);
    expect(name, isNull);
  });

  test('导出只包含可迁移设置，预览和取消都不修改数据', () async {
    final original = await load(source());
    expect(await original.exportBackup(), isTrue);
    expect(name, matches(r'^kite-backup-\d{4}-\d{2}-\d{2}\.json$'));
    final text = utf8.decode(file!);
    expect(text, contains('sample-only'));
    expect(text, contains(remote));
    for (final key in [
      'only-on-source',
      'clash_secret',
      'traffic',
      'delays',
      'cache_file',
      'clash_api',
    ]) {
      expect(text, isNot(contains(key)));
    }
    final s = await load({'clash_secret': 'destination'});
    calls.clear();
    final preview = (await s.pickBackup())!;
    expect(preview.nodes.single.name, 'JP');
    expect(preview.siteRules.single.site, 'example.com');
    expect(s.nodes, isEmpty);
    expect(s.appearance.value, Appearance.system);
    cancelSave = true;
    expect(await s.exportBackup(), isFalse);
    file = null;
    expect(await s.pickBackup(), isNull);
    expect(calls, isEmpty);
    expect((await SharedPreferences.getInstance()).getKeys(), {'clash_secret'});
  });

  test('连接中整份恢复只检查与重载一次，使用本机密钥且重开后设置仍在', () async {
    final original = await load(source());
    await original.exportBackup();
    final s = await load({'clash_secret': 'destination'});
    await s.importText('hy2://test@old.example#old');
    await s.saveSiteRule(const SiteRule(site: 'old.example', direct: false));
    events.success('started');
    await pumpEventQueue();
    calls.clear();
    final preview = (await s.pickBackup())!;
    await s.restoreBackup(preview);
    expect(calls.map((c) => c.method), [
      'checkConfig',
      'setConnectOnBoot',
      'setHiddenFromRecents',
      'start',
    ]);
    expect(calls[1].arguments, isTrue);
    expect(calls[2].arguments, isTrue);
    final start = calls.last.arguments['config'] as String;
    expect(calls.first.arguments, start);
    expect(start, isNot(contains('old.example')));
    final json = jsonDecode(start);
    expect(json['experimental']['clash_api']['secret'], 'destination');
    expect(json['experimental']['clash_api']['default_mode'], 'Global');
    expect(json['outbounds'][0]['default'], 'one');
    expect(json['inbounds'][0]['include_package'], contains('com.example.app'));
    expect(start, contains('ads-all'));
    expect(s.appearance.value, Appearance.dark);
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.selected, 'one');
    expect(reloaded.nodes.single.subscriptionId, 'sub');
    expect(reloaded.subscriptions.single.url.toString(), remote);
    expect(reloaded.mode, RouteMode.global);
    expect(reloaded.appScope, AppScope.include);
    expect(reloaded.scopedApps, {'com.example.app'});
    expect(reloaded.siteRules.single.site, 'example.com');
    expect(
      reloaded.blockAds &&
          reloaded.connectOnBoot &&
          reloaded.connectOnLaunch &&
          reloaded.hiddenFromRecents,
      isTrue,
    );
    expect(reloaded.appearance.value, Appearance.dark);
  });

  test('文件损坏或内核拒绝时不写偏好、不动当前连接、不同步系统开关', () async {
    final original = await load(source());
    await original.exportBackup();
    final saved = file;
    final s = await load({'clash_secret': 'destination'});
    await s.importText('hy2://demo@old.example#old');
    final prefs = await SharedPreferences.getInstance();
    final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};
    events.success('started');
    await pumpEventQueue();
    calls.clear();
    file = Uint8List.fromList([255, 254]);
    await expectLater(s.pickBackup(), throwsFormatException);
    file = utf8.encode('{"format":"kite-backup","version":42}');
    await expectLater(s.pickBackup(), throwsFormatException);
    file = saved;
    reject = true;
    await expectLater(
      s.restoreBackup((await s.pickBackup())!),
      throwsA(isA<ConfigNotApplied>()),
    );
    expect(calls.single.method, 'checkConfig');
    expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
    expect(s.nodes.single.name, 'old');
    expect(s.status, VpnStatus.started);
  });

  test('空备份清除节点、恢复关闭的开关并断开', () async {
    final empty = await load({});
    await empty.exportBackup();
    final s = await load(source());
    events.success('started');
    await pumpEventQueue();
    calls.clear();
    await s.restoreBackup((await s.pickBackup())!);
    expect(calls.map((c) => c.method), [
      'setConnectOnBoot',
      'setHiddenFromRecents',
      'clearConfig',
      'stop',
    ]);
    expect(calls.first.arguments, isFalse);
    expect(calls[1].arguments, isFalse);
    expect(s.nodes, isEmpty);
    expect(s.subscriptions, isEmpty);
    expect(s.selected, autoTag);
    expect(s.appearance.value, Appearance.system);
    expect(
      s.connectOnBoot || s.connectOnLaunch || s.hiddenFromRecents,
      isFalse,
    );
  });

  Future<HttpServer> subscriptionServer() async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    return server;
  }

  test('恢复后可重新导入同一地址，旧下载晚到不会覆盖新节点', () async {
    final empty = await load({});
    await empty.exportBackup();
    final s = await load({});
    final reply = Completer<void>(), request = Completer<void>();
    final server = await subscriptionServer();
    server.listen((r) async {
      final first = !request.isCompleted;
      if (first) {
        request.complete();
        await reply.future;
      }
      final name = first ? 'old' : 'new';
      r.response.write(
        base64.encode(utf8.encode('hy2://example@$name.example#$name')),
      );
      await r.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/sub');
    final adding = s.addSubscription(url);
    await request.future;
    await s.restoreBackup((await s.pickBackup())!);
    expect(s.subscriptions, isEmpty);
    expect(s.nodes, isEmpty);
    await s.addSubscription(url);
    reply.complete();
    await expectLater(adding, throwsA(isA<SubscriptionCancelled>()));
    expect(s.subscriptions.single.url, url);
    expect(s.nodes.single.name, 'new');
  });

  test('删除确认后发出的刷新不能写回已删订阅，重加同网址后备份仍能恢复', () async {
    final server = await subscriptionServer();
    final requested = Completer<void>(), reply = Completer<void>();
    server.listen((request) async {
      final old = !requested.isCompleted;
      if (old) {
        requested.complete();
        await reply.future;
      }
      final host = old ? 'late.example' : 'new.example';
      request.response.write(base64.encode(utf8.encode('hy2://demo@$host')));
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/sub');
    final state = await load({
      ...source(),
      'subscriptions': jsonEncode([
        {'id': 'sub', 'url': url.toString()},
      ]),
    });
    await state.importText('hy2://demo@manual.example');
    final old = state.subscriptions.single;
    final deletion = state.removeSubscription(old.id);
    // 删除还在检查剩余节点时，原订阅卡片仍能发出刷新请求。
    final refresh = state.refreshSubscription(old);
    await requested.future;
    await deletion;
    expect(state.subscriptions, isEmpty);
    expect(state.selected, autoTag);
    await state.addSubscription(url);
    final current = state.subscriptions.single.id;
    expect(current, isNot(old.id));
    calls.clear();
    reply.complete();
    await expectLater(refresh, throwsA(isA<SubscriptionCancelled>()));
    expect(calls, isEmpty);
    expect(state.refreshing, isEmpty);
    expect(await state.exportBackup(), isTrue);
    final backup = (await state.pickBackup())!;
    expect(backup.nodes.map((n) => n.name), ['manual.example', 'new.example']);
    expect(backup.nodes.last.subscriptionId, current);
  });

  test('旧版混贴地址随备份保留，恢复与刷新均不向原服务器传出第二条链接', () async {
    final server = await subscriptionServer();
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.write(
        base64.encode(utf8.encode('hy2://demo@new.example')),
      );
      await request.response.close();
    });
    final address = 'http://127.0.0.1:${server.port}/sub';
    final joined = Uri.parse('$address\nhy2://fixture@other.example');
    final original = await load({
      ...source(),
      'subscriptions': jsonEncode([
        {'id': 'sub', 'url': joined.toString()},
      ]),
    });
    expect(await original.exportBackup(), isTrue);
    final target = await load({});
    await target.restoreBackup((await target.pickBackup())!);
    final stored = target.subscriptions.single;
    expect(stored.url, joined);
    calls.clear();
    await expectLater(
      target.refreshSubscription(stored),
      throwsA(isA<SubscriptionException>()),
    );
    expect(requests, 0);
    expect(calls, isEmpty);
    expect(target.refreshing, isEmpty);
    expect(target.selected, 'one');
    expect(target.nodes.single.outbound['server'], 'node.example');
    await target.removeSubscription(stored.id);
    await target.addSubscription(Uri.parse(address));
    expect(requests, 1);
    expect(target.nodes.single.outbound['server'], 'new.example');
  });

  test('旧版同一地址的不同订阅可导出恢复，保留各自的节点和选中项', () async {
    final prefs = source();
    final first = (jsonDecode(prefs['nodes'] as String) as List).single;
    prefs['subscriptions'] = jsonEncode([
      {'id': 'sub', 'url': remote},
      {'id': 'sub2', 'url': remote},
    ]);
    prefs['nodes'] = jsonEncode([
      first,
      {...first as Map, 'id': 'two', 'name': 'US', 'subscription': 'sub2'},
    ]);
    prefs['selected'] = 'two';
    final original = await load(prefs);
    expect(await original.exportBackup(), isTrue);
    final target = await load({});
    await target.restoreBackup((await target.pickBackup())!);
    expect(target.subscriptions.map((s) => s.id), ['sub', 'sub2']);
    expect(target.nodes.map((n) => n.subscriptionId), ['sub', 'sub2']);
    expect(target.selected, 'two');
    await target.removeSubscription('sub');
    expect(target.nodes.single.id, 'two');
    expect(target.subscriptions.single.id, 'sub2');
  });
}
