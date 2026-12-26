import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final systemCalls = <MethodCall>[];
  Iterable<MethodCall> starts() => calls.where((c) => c.method == 'start');
  String launchJson(MethodCall call) =>
      (call.arguments as Map)['config'] as String;
  Map launchConfig(MethodCall call) => jsonDecode(launchJson(call)) as Map;
  late MockStreamHandlerEventSink statusSink;

  // 测试绑定默认拦截网络请求, 这里要连本机的假 clash_api.
  HttpOverrides.global = null;

  /// started 之后会访问 clash_api, 给一个只会空回应的假服务.
  Future<void> serveClashApi() async {
    final server = await HttpServer.bind('127.0.0.1', 9797);
    server.listen((request) async {
      if (request.uri.path == '/connections') {
        request.response.write('{"uploadTotal":5,"downloadTotal":7}');
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
  }

  setUp(() {
    calls.clear();
    systemCalls.clear();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') return null;
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('kite/system'), (
      call,
    ) async {
      systemCalls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          statusSink = sink;
          sink.success('stopped');
        },
      ),
    );
  });

  test('节点, 选择, 模式和外观在重新加载后保留', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com#one\nhy2://b@y.com#two');
    await state.select(state.nodes.last.id);
    await state.setMode(RouteMode.global);
    await state.setAppearance(Appearance.dark);

    final reloaded = await AppState.load();
    expect(reloaded.nodes.map((node) => node.name), ['one', 'two']);
    expect(reloaded.selected, state.nodes.last.id);
    expect(reloaded.mode, RouteMode.global);
    expect(reloaded.appearance.value, Appearance.dark);
  });

  test('删除选中的节点后回到自动', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com');
    await state.select(state.nodes.single.id);
    await state.removeNode(state.nodes.single.id);
    expect(state.nodes, isEmpty);
    expect(state.selected, autoTag);
  });

  test('保存同 id 的节点是覆盖而不是追加', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com#old');
    final node = state.nodes.single;
    await state.saveNode(
      Node(id: node.id, name: 'new', outbound: node.outbound),
    );
    expect(state.nodes.single.name, 'new');
  });

  test('订阅: 刷新只替换自己的节点, 失败时不动现有节点', () async {
    var links = 'hy2://a@x.com#one\nhy2://a@x.com#two\ntrojan://a@x.com';
    var status = HttpStatus.ok;
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      request.response
        ..statusCode = status
        ..write(base64.encode(utf8.encode(links)));
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final url = Uri.parse('http://127.0.0.1:${server.port}/sub');

    final state = await AppState.load();
    await state.importText('hy2://a@x.com#manual');
    expect(await state.addSubscription(url), 1);
    expect(state.nodes.map((node) => node.name), ['manual', 'one', 'two']);
    final two = state.nodes.last.id;
    await state.select(two);

    links = 'hy2://b@y.com#two\nhy2://b@y.com#three';
    // 地址相同等于刷新, 不会多出一个订阅.
    expect(await state.addSubscription(url), 0);
    expect(state.subscriptions, hasLength(1));
    expect(state.nodes.map((node) => node.name), ['manual', 'two', 'three']);
    expect(state.selected, two);
    expect(state.nodes[1].outbound['server'], 'y.com');

    status = HttpStatus.forbidden;
    await expectLater(
      state.refreshSubscription(state.subscriptions.single),
      throwsA(isA<SubscriptionException>()),
    );
    expect(state.nodes, hasLength(3));
    expect(state.refreshing, isEmpty);

    final reloaded = await AppState.load();
    expect(reloaded.subscriptions.single.url, url);
    expect(
      reloaded.nodes.last.subscriptionId,
      reloaded.subscriptions.single.id,
    );

    await state.removeSubscription(state.subscriptions.single.id);
    expect(state.nodes.single.name, 'manual');
    expect(state.selected, autoTag);
    expect(state.subscriptions, isEmpty);
  });

  test('正式配置校验失败指出节点，并保留原节点和启动文件', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com#old');
    final old = state.nodes.single;
    calls.clear();
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') {
        final config = jsonDecode(call.arguments as String);
        expect(config['inbounds'].first['type'], 'tun');
        expect(config['route']['rule_set'].first['type'], 'local');
        final outs = config['outbounds'] as List;
        final i = outs.indexWhere((n) => n['server'] == 'bad.example');
        if (i >= 0) {
          throw PlatformException(
            code: 'INVALID_CONFIG',
            message: 'initialize outbound[$i]: TLS required',
          );
        }
      } else {
        calls.add(call);
      }
      return null;
    });
    await expectLater(
      state.importText(
        '[{"type":"hysteria2","tag":"东京","server":"ok.example","server_port":443,"tls":{"enabled":true}},'
        '{"type":"hysteria2","tag":"香港","server":"bad.example","server_port":443}]',
      ),
      throwsA(
        isA<FormatException>().having((e) => e.message, '节点', '节点「香港」：请启用 TLS'),
      ),
    );
    expect(state.nodes.single.id, old.id);
    expect(calls, isEmpty);
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.nodes.single.id, old.id);
  });

  test('两个旧坏节点能逐个删除，修好前不写磁贴、不重载', () async {
    SharedPreferences.setMockInitialValues({
      'nodes': jsonEncode([
        for (final id in ['a', 'b'])
          {
            'id': id,
            'name': id,
            'outbound': {
              'type': 'hysteria2',
              'server': '$id.example',
              'server_port': '443',
            },
          },
        {
          'id': 'c',
          'name': 'c',
          'outbound': {
            'type': 'hysteria2',
            'server': 'c.example',
            'server_port': 443,
            'tls': {'enabled': true},
          },
        },
      ]),
      'selected': 'a',
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await expectLater(state.removeNode('a'), throwsA(isA<ConfigNotApplied>()));
    expect(state.nodes.map((n) => n.id), ['b', 'c']);
    expect(state.selected, autoTag);
    await expectLater(
      state.setBlockAds(true),
      throwsA(isA<ConfigNotApplied>()),
    );
    expect(calls, isEmpty);
    await state.removeNode('b');
    expect(calls.single.method, 'saveConfig');
    expect(launchJson(calls.single), contains('ads-all'));
    expect(state.nodes.single.id, 'c');
  });

  test('两次新增同时等待内核校验，第二次基于第一批结果追加', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    final gate = Completer<void>();
    final reached = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig' && !reached.isCompleted) {
        reached.complete();
        await gate.future;
      }
      if (call.method == 'saveConfig') calls.add(call);
      return null;
    });
    final first = state.importText('hy2://a@x.com#A');
    await reached.future;
    final second = state.importText('hy2://b@y.com#B');
    gate.complete();
    await Future.wait([first, second]);
    expect(state.nodes.map((n) => n.name), ['A', 'B']);
    expect(launchJson(calls.last), allOf(contains('x.com'), contains('y.com')));
  });

  test('分应用: 重新加载后保留, 连接中只在真的有变化时重载', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    await state.setAppScope(AppScope.include, {'a'});
    expect(starts(), isEmpty);

    statusSink.success('started');
    await pumpEventQueue();
    await state.setAppScope(AppScope.include, {'a'});
    expect(starts(), isEmpty);
    await state.setAppScope(AppScope.include, {'a', 'b'});
    final config = launchConfig(starts().single);
    expect(config['inbounds'].first['include_package'], contains('b'));
    await state.setAppScope(AppScope.all, {'a', 'b'});
    await state.setAppScope(AppScope.all, {'a'});
    expect(starts(), hasLength(2));

    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.appScope, AppScope.all);
    expect(reloaded.scopedApps, {'a'});
  });

  test('规则: 同一网址只留一条, 重新加载后保留, 连接中改动才重载', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    Iterable<String> sites() =>
        state.siteRules.map((rule) => '${rule.site} ${rule.direct}');
    Future<void> add(String site, {bool direct = false, SiteRule? old}) =>
        state.saveSiteRule(
          SiteRule(site: site, direct: direct),
          old: old,
        );

    calls.clear();
    await add('a.com');
    expect(calls.single.method, 'saveConfig');
    expect(launchJson(calls.single), contains('"domain_suffix":"a.com"'));
    await add('b.com');
    await add('c.com');
    expect(sites(), ['c.com false', 'b.com false', 'a.com false']);
    // 重复添加等于修改原来那条.
    await add('b.com', direct: true);
    expect(sites(), ['c.com false', 'b.com true', 'a.com false']);
    // 改成已有的网址, 留在自己的位置, 去掉重复的.
    await add('a.com', direct: true, old: state.siteRules.first);
    expect(sites(), ['a.com true', 'b.com true']);
    expect(starts(), isEmpty);

    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.siteRules.map((rule) => rule.site), ['a.com', 'b.com']);

    statusSink.success('started');
    await pumpEventQueue();
    await reloaded.saveSiteRule(
      const SiteRule(site: 'a.com', direct: true),
      old: reloaded.siteRules.first,
    );
    expect(starts(), isEmpty);
    await reloaded.removeSiteRule(reloaded.siteRules.first);
    expect(reloaded.siteRules.single.site, 'b.com');
    expect(starts(), hasLength(1));
  });

  test('广告拦截: 重新加载后保留, 磁贴配置跟着更新, 连接中切换才重载', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    expect(state.blockAds, isFalse);
    calls.clear();
    await state.setBlockAds(true);
    expect(calls.single.method, 'saveConfig');
    expect(launchJson(calls.single), contains('ads-all'));

    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.blockAds, isTrue);
    statusSink.success('started');
    await pumpEventQueue();
    await reloaded.setBlockAds(false);
    expect(launchJson(starts().single), isNot(contains('ads-all')));
  });

  test('启动时连改规则和应用名单，只用最终配置重载一次，启动本身已保存', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    calls.clear();
    statusSink.success('starting');
    await pumpEventQueue();
    final changes = [
      state.setBlockAds(true),
      state.setAppScope(AppScope.include, {'app.demo'}),
      state.saveSiteRule(const SiteRule(site: 'demo.example', direct: true)),
    ];
    await pumpEventQueue();
    expect(starts(), isEmpty);
    statusSink.success('started');
    await Future.wait(changes);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(calls.map((c) => c.method), ['start']);
    final config = launchConfig(starts().single);
    expect(config['inbounds'].first['include_package'], contains('app.demo'));
    expect(jsonEncode(config['route']), contains('demo.example'));
    expect(jsonEncode(config['route']), contains('ads-all'));
  });

  test('启动期间删光节点，启动结束后会停止并清除磁贴配置', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    statusSink.success('starting');
    await pumpEventQueue();
    calls.clear();
    final removing = state.removeNode(state.nodes.single.id);
    await pumpEventQueue();
    statusSink.success('started');
    await removing;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(calls.map((c) => c.method), ['clearConfig', 'stop']);
  });

  test('重载尚未发出 starting 时继续改设置，不并发启动也不丢最后一次修改', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    statusSink.success('started');
    await pumpEventQueue();
    calls.clear();
    final release = Completer<void>();
    final first = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') return null;
      calls.add(call);
      if (call.method == 'start' && !first.isCompleted) {
        first.complete();
        await release.future;
      }
      return null;
    });
    final enabling = state.setBlockAds(true);
    await first.future;
    final disabling = state.setBlockAds(false);
    await pumpEventQueue();
    expect(starts(), hasLength(1));
    statusSink.success('starting');
    await pumpEventQueue();
    statusSink.success('started');
    release.complete();
    await Future.wait([enabling, disabling]);
    expect(calls.map((c) => c.method), ['start', 'start']);
    expect(launchJson(starts().first), contains('ads-all'));
    expect(launchJson(starts().last), isNot(contains('ads-all')));
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });

  test('重载途中从通知断开，待生效的改动只保存，不会重新连接', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    calls.clear();
    statusSink.success('starting');
    await pumpEventQueue();
    final change = state.setBlockAds(true);
    await pumpEventQueue();
    statusSink.success('stopping');
    await pumpEventQueue();
    expect(calls, isEmpty);
    // Android 已在 VpnState.publish 屏蔽旧任务迟到的 started。
    statusSink.success('stopped');
    await change;
    expect(calls.single.method, 'saveConfig');
    expect(launchJson(calls.single), contains('ads-all'));
  });

  test('启动中只改模式和选择，结束后通过 clash_api 切换，不重载', () async {
    final server = await HttpServer.bind('127.0.0.1', 9797);
    addTearDown(() => server.close(force: true));
    final applied = <String, Object?>{};
    server.listen((r) async {
      final body = await utf8.decodeStream(r);
      if (body.isNotEmpty) applied[r.uri.path] = jsonDecode(body);
      if (r.uri.path == '/connections') {
        r.response.write('{"uploadTotal":0,"downloadTotal":0}');
      }
      await r.response.close();
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    final id = state.nodes.single.id;
    calls.clear();
    statusSink.success('starting');
    await pumpEventQueue();
    final changes = [state.select(id), state.setMode(RouteMode.direct)];
    await pumpEventQueue();
    statusSink.success('started');
    await Future.wait(changes);
    expect(calls.map((c) => c.method), ['saveConfig']);
    expect(applied['/configs'], {'mode': 'Direct'});
    expect(applied['/proxies/proxy'], {'name': id});
  });

  test('打开时自动连接: 开了开关, 有节点且未连接才连', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.setConnectOnLaunch(true);
    await state.launched();
    expect(starts(), isEmpty);

    await state.importText('hy2://a@x.com#one');
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    await reloaded.launched();
    expect(jsonDecode(starts().single.arguments['nodeNames'] as String), {
      state.nodes.single.id: 'one',
    });

    await reloaded.setConnectOnLaunch(false);
    calls.clear();
    await reloaded.launched();
    expect(starts(), isEmpty);
  });

  test('打开时已经连着, 不重新连接', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    await state.setConnectOnLaunch(true);
    statusSink.success('started');
    await pumpEventQueue();
    await state.launched();
    expect(starts(), isEmpty);
  });

  test('自动换节点按 ID 同步，同名也能区分，不会重新订阅流量', () async {
    final server = await HttpServer.bind('127.0.0.1', 9797);
    addTearDown(() => server.close(force: true));
    final subscribed = Completer<void>();
    var subscriptions = 0;
    server.listen((request) async {
      if (request.uri.path == '/connections') {
        request.response.write('{"uploadTotal":5,"downloadTotal":7}');
      } else if (request.uri.path == '/traffic') {
        if (++subscriptions == 1) subscribed.complete();
      }
      await request.response.close();
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com#JP\nhy2://b@y.com#JP');
    final [a, b] = state.nodes;
    statusSink.success('started');
    statusSink.success({'auto': a.id});
    await subscribed.future;
    expect(state.autoPick?.id, a.id);
    statusSink.success({'auto': b.id});
    await pumpEventQueue();
    expect(state.autoPick?.id, b.id);
    expect(subscriptions, 1);
    expect(state.trafficTotal, (up: 5, down: 7));
    statusSink.success('stopped');
    await pumpEventQueue();
    expect(state.autoPick, isNull);
  });

  test('总流量: 打开前的也算, 重载后接着累加, 断开后归零', () async {
    await serveClashApi();
    final state = await AppState.load();
    addTearDown(state.dispose);
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    statusSink.success('started');
    await settle();
    expect(state.trafficTotal, (up: 5, down: 7));
    statusSink.success('starting');
    statusSink.success('started');
    await settle();
    expect(state.trafficTotal, (up: 10, down: 14));
    statusSink.success('stopping');
    statusSink.success('stopped');
    await settle();
    expect(state.trafficTotal, (up: 0, down: 0));
  });

  test('开机连接和从最近任务隐藏: 交给系统, 隐藏在下次打开时重新应用', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    expect(systemCalls, isEmpty);
    await state.setConnectOnBoot(true);
    await state.setHiddenFromRecents(true);
    expect(systemCalls.map((call) => call.method), [
      'setConnectOnBoot',
      'setHiddenFromRecents',
    ]);

    systemCalls.clear();
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.connectOnBoot, isTrue);
    expect(systemCalls.single.method, 'setHiddenFromRecents');
    expect(systemCalls.single.arguments, isTrue);
  });

  test('连接时把完整配置交给内核', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com');
    calls.clear();
    await state.connect();
    expect(calls.single.method, 'start');
    final config = launchConfig(calls.single);
    expect(config['inbounds'].first['type'], 'tun');
  });

  test('未连接时改节点, 模式或分应用名单, 磁贴用的配置跟着更新, 删光后清除', () async {
    final state = await AppState.load();
    await state.importText('hy2://a@x.com');
    final id = state.nodes.single.id;
    expect(calls.single.method, 'saveConfig');
    final config = launchConfig(calls.single);
    expect(
      (config['outbounds'] as List).map((out) => out['tag']),
      contains(id),
    );

    calls.clear();
    await state.setAppScope(AppScope.include, {'app.a'});
    expect(calls.single.method, 'saveConfig');
    final scoped = launchConfig(calls.single);
    expect(scoped['inbounds'].first['include_package'], contains('app.a'));

    calls.clear();
    await state.setMode(RouteMode.global);
    expect(calls.single.method, 'saveConfig');
    final global = launchConfig(calls.single);
    expect(global['experimental']['clash_api']['default_mode'], 'Global');

    calls.clear();
    await state.removeNode(id);
    expect(calls.single.method, 'clearConfig');
  });

  /// 假 clash_api, 每次测延迟都等 [gate] 完成才回应.
  Future<void> serveDelays(Future<void> gate) async {
    final server = await HttpServer.bind('127.0.0.1', 9797);
    server.listen((request) async {
      if (request.uri.path.endsWith('/delay')) {
        await gate;
        request.response.write('{"delay":42}');
      } else if (request.uri.path == '/connections') {
        request.response.write('{"uploadTotal":0,"downloadTotal":0}');
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
  }

  test('未连接时同时测延迟和出口, 共用一个测试内核, 都测完才关, 连接后结果保留', () async {
    final gate = Completer<void>();
    await serveDelays(gate.future);
    final state = await AppState.load();
    await pumpEventQueue();
    await state.importText('hy2://a@x.com');
    final id = state.nodes.single.id;
    calls.clear();

    final delays = state.testDelays();
    // 9798 端口没有服务, 出口很快以失败结束.
    await state.testExits();
    expect(state.exits, {id: null});
    expect([for (final call in calls) call.method], ['startTest']);
    final config = jsonDecode(calls.single.arguments as String) as Map;
    expect(config['inbounds'].single['type'], 'mixed');

    gate.complete();
    await delays;
    expect(state.delays, {id: 42});
    expect([for (final call in calls) call.method], ['startTest', 'stopTest']);

    statusSink.success('starting');
    await pumpEventQueue();
    expect(state.delays, {id: 42});
    final saving = state.saveNode(state.nodes.single);
    await pumpEventQueue();
    expect(state.delays, isEmpty);
    // 未完成的启动会延后配置写入。模拟这次启动中止后仍应保存。
    statusSink.success('stopped');
    await saving;
    expect(calls.last.method, 'saveConfig');
    state.dispose();
  });

  test('测速中修改同一节点，出口测试等待旧内核关闭并使用新服务器', () async {
    final gate = Completer<void>();
    await serveDelays(gate.future);
    final state = await AppState.load();
    addTearDown(state.dispose);
    await pumpEventQueue();
    await state.importText('hy2://a@old.example#JP');
    final node = state.nodes.single;
    calls.clear();
    final delays = state.testDelays();
    await pumpEventQueue();
    await state.saveNode(
      Node(
        id: node.id,
        name: node.name,
        outbound: {...node.outbound, 'server': 'new.example'},
      ),
    );
    final exits = state.testExits();
    await pumpEventQueue();
    final waiting = state.exits.isEmpty && state.testingExits;
    gate.complete();
    await Future.wait([delays, exits]);
    final sessions = calls.where((c) => c.method.endsWith('Test'));
    expect(sessions.map((c) => c.method), [
      'startTest',
      'stopTest',
      'startTest',
      'stopTest',
    ]);
    expect(waiting, isTrue);
    expect(sessions.elementAt(2).arguments, contains('new.example'));
    expect(state.delays, isEmpty);
    expect(state.exits, {node.id: null});
  });

  test('测到一半点了连接, 这次的结果作废; 已连接时直接用现有内核', () async {
    final gate = Completer<void>();
    await serveDelays(gate.future);
    final state = await AppState.load();
    await pumpEventQueue();
    await state.importText('hy2://a@x.com');
    calls.clear();

    final interrupted = state.testDelays();
    await pumpEventQueue();
    statusSink.success('started');
    await pumpEventQueue();
    gate.complete();
    await interrupted;
    expect(state.delays, isEmpty);
    expect(state.testing, isFalse);

    calls.clear();
    await state.testDelays();
    expect(state.delays, {state.nodes.single.id: 42});
    expect(calls, isEmpty);
    state.dispose();
  });

  for (final stopEarly in [false, true]) {
    test('启动后${stopEarly ? '马上停止, 不' : ''}订阅流量', () async {
      final server = await HttpServer.bind('127.0.0.1', 9797);
      final gate = Completer<void>();
      final reached = Completer<void>();
      final paths = <String>[];
      server.listen((request) async {
        paths.add(request.uri.path);
        if (request.uri.path == '/connections') {
          reached.complete();
          await gate.future;
          request.response.write('{"uploadTotal":5,"downloadTotal":7}');
        }
        if (request.uri.path == '/traffic') {
          for (var i = 0; i <= trafficHistoryLength; i++) {
            request.response.writeln('{"up":$i,"down":0}');
          }
        }
        await request.response.close();
      });

      final state = await AppState.load();
      await pumpEventQueue();
      statusSink.success('started');
      await reached.future;
      if (stopEarly) statusSink.success('stopping');
      await pumpEventQueue();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(paths.contains('/traffic'), !stopEarly);
      // 多推一条, 最早的那条应被挤掉.
      expect(
        [for (final item in state.trafficHistory) item.up],
        stopEarly
            ? isEmpty
            : [for (var i = 1; i <= trafficHistoryLength; i++) i],
      );
      expect(state.trafficTotal.up, stopEarly ? 0 : 5 + 60 * 61 ~/ 2);
      state.dispose();
      await server.close(force: true);
    }, timeout: const Timeout(Duration(seconds: 5)));
  }
}
