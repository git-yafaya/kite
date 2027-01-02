import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/hysteria2.dart';
import 'package:kite/config/node.dart';
import 'package:kite/config/singbox_config.dart';
import 'package:kite/config/site_rule.dart';
import 'package:kite/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 每份测试使用独立的本机端口，多份工作区可同时运行。
class _LocalApi extends HttpOverrides {
  _LocalApi(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (_, _, _) =>
            Socket.startConnect('127.0.0.1', port);
}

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

  Future<HttpServer> localApi() async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    HttpOverrides.global = _LocalApi(server.port);
    addTearDown(() => HttpOverrides.global = null);
    addTearDown(() => server.close(force: true));
    return server;
  }

  void sample(int up, int down, int totalUp, int totalDown) =>
      statusSink.success({
        'up': up,
        'down': down,
        'totalUp': totalUp,
        'totalDown': totalDown,
      });

  late List<Map<String, Object>> installed;
  setUp(() {
    calls.clear();
    systemCalls.clear();
    installed = [];
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') return null;
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => installed,
    );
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

    links =
        'hy2://b@y.com#two\nhy2://b@y.com#three\n'
        'hy2://fixture@:443\nvless://demo@ ?security=tls&type=ws';
    // 地址相同等于刷新, 不会多出一个订阅.
    expect(await state.addSubscription(url), 2);
    expect(state.subscriptions, hasLength(1));
    expect(state.nodes.map((node) => node.name), ['manual', 'two', 'three']);
    expect(state.selected, two);
    expect(state.nodes[1].outbound['server'], 'y.com');

    links = 'hy2://fixture@';
    await expectLater(
      state.refreshSubscription(state.subscriptions.single),
      throwsFormatException,
    );
    expect(state.nodes.map((node) => node.name), ['manual', 'two', 'three']);
    expect(state.selected, two);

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

  test('订阅满一天才自动刷新，失败时不报错并保留节点，下次再试', () async {
    var links = 'hy2://a@x.com#one';
    var status = HttpStatus.ok;
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requests++;
      request.response
        ..statusCode = status
        ..write(base64.encode(utf8.encode(links)));
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({
      'release_checked_at': DateTime.now().millisecondsSinceEpoch,
    });
    var state = await AppState.load();
    await state.addSubscription(
      Uri.parse('http://127.0.0.1:${server.port}/sub'),
    );
    await state.refreshDaily();
    expect(requests, 1);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'refreshed_at',
      jsonEncode({
        state.subscriptions.single.id: DateTime.now()
            .subtract(const Duration(days: 1))
            .millisecondsSinceEpoch,
      }),
    );
    state = await AppState.load();
    statusSink.success('started');
    calls.clear();
    status = HttpStatus.badGateway;
    await state.refreshDaily();
    expect(requests, 2);
    expect(state.nodes.single.name, 'one');

    status = HttpStatus.ok;
    links = '';
    await state.refreshDaily();
    expect(requests, 3);
    expect(state.nodes.single.name, 'one');
    expect(starts(), isEmpty);

    links = 'hy2://b@y.com#two';
    await Future.wait([state.refreshDaily(), state.refreshDaily()]);
    expect(requests, 4);
    expect(state.nodes.single.name, 'two');
    expect(starts(), hasLength(1));

    state = await AppState.load();
    await state.refreshDaily();
    expect(requests, 4);
  });

  test('同名订阅换序、插入和删除后，手选项一直指向原节点，移除后回到自动', () async {
    var ports = [443, 8443];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final links = ports
          .map((port) => 'hy2://demo@node.example:$port')
          .join('\n');
      request.response.write(base64.encode(utf8.encode(links)));
      await request.response.close();
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.addSubscription(
      Uri.parse('http://127.0.0.1:${server.port}/sub'),
    );
    final source = state.subscriptions.single;
    final first = state.nodes.first.id;
    await state.select(first);
    for (ports in [
      [8443, 443],
      [9443, 443, 8443],
      [443, 8443],
    ]) {
      await state.refreshSubscription(source);
      expect(state.selected, first);
      final config = launchConfig(calls.last);
      final outbounds = config['outbounds'] as List;
      expect(outbounds.first['default'], first);
      expect(
        outbounds.singleWhere((n) => n['tag'] == first)['server_port'],
        443,
      );
    }
    ports = [8443];
    await state.refreshSubscription(source);
    expect(state.selected, autoTag);
    expect(state.nodes.single.outbound['server_port'], 8443);
  });

  test('截断的 gzip 订阅不能用半个地址覆盖原节点和选择', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final body = base64.encode(
      utf8.encode('hy2://demo@a.example#first\nhy2://demo@b.example#second'),
    );
    var data = gzip.encode(ascii.encode(body));
    server.listen((request) async {
      request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      request.response.contentLength = data.length;
      request.response.add(data);
      await request.response.close();
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.addSubscription(
      Uri.parse('http://127.0.0.1:${server.port}/sub'),
    );
    final source = state.subscriptions.single;
    final selected = state.nodes.last.id;
    await state.select(selected);
    calls.clear();
    data = data.sublist(0, data.length ~/ 2);
    await expectLater(
      state.refreshSubscription(source),
      throwsA(isA<SubscriptionException>()),
    );
    expect(state.refreshing, isEmpty);
    expect(calls, isEmpty);
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.nodes.map((node) => node.name), ['first', 'second']);
    expect(reloaded.selected, selected);
  });

  test('非法订阅端口给出可显示的错误，保留现有节点', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://demo@node.example#kept');
    for (final port in [-1, 0, 65536]) {
      await expectLater(
        state.addSubscription(Uri.parse('http://127.0.0.1:$port/sub')),
        throwsA(
          isA<SubscriptionException>().having(
            (e) => e.message,
            '提示',
            contains('端口'),
          ),
        ),
      );
    }
    expect(state.nodes.single.name, 'kept');
    expect(state.subscriptions, isEmpty);
    expect(state.refreshing, isEmpty);
  });

  test('同地址并行导入、刷新时重新粘贴地址都只下载并应用一次', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      final link = 'hy2://demo@node.example#node-${++requests}';
      request.response.write(base64.encode(utf8.encode(link)));
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/sub');
    final state = await AppState.load();
    addTearDown(state.dispose);
    await Future.wait([state.addSubscription(url), state.addSubscription(url)]);
    expect(requests, 1);
    final source = state.subscriptions.single;
    expect(state.nodes.single.name, 'node-1');
    expect(state.nodes.single.subscriptionId, source.id);
    calls.clear();
    final refresh = state.refreshSubscription(source);
    final pasting = state.addSubscription(url);
    expect(state.refreshing, {source.id});
    await Future.wait([refresh, pasting]);
    expect(requests, 2);
    expect(state.subscriptions.single.id, source.id);
    expect(state.nodes.single.name, 'node-2');
    expect(calls.where((c) => c.method == 'saveConfig'), hasLength(1));
    expect(state.refreshing, isEmpty);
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
        expect(
          config['route']['rule_set'].first['initial_path'],
          'rule-sets/geosite-cn.srs',
        );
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

  test('固定端口改成跳跃范围时检查保留的间隔，失败不改节点和启动配置', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText(
      '{"type":"hysteria2","tag":"PortLab","server":"node.example",'
      '"server_port":443,"tls":{"enabled":true},"hop_interval":"1s"}',
    );
    calls.clear();
    final old = state.nodes.single;
    const fields = Hysteria2Fields(
      server: 'node.example',
      ports: '443,8000-8100',
    );
    final edited = Node(
      id: old.id,
      name: old.name,
      outbound: fields.applyTo(old.outbound),
    );
    await expectLater(
      state.saveNode(edited),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          '节点与字段',
          allOf(contains('PortLab'), contains('hop_interval')),
        ),
      ),
    );
    expect(state.nodes.single, same(old));
    expect(calls, isEmpty);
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

  test('同一 IPv6 的全写和缩写只留最后确认的去向，重开后与启动配置一致', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://demo@node.example');
    const full = '2001:0DB8:0000:0000:0000:0000:0000:0001';
    const short = '2001:db8::1';
    await state.saveSiteRule(const SiteRule(site: full, direct: true));
    await state.saveSiteRule(const SiteRule(site: '2001:db8::2', direct: true));
    for (final site in [short, full]) {
      final direct = site == full;
      await state.saveSiteRule(SiteRule(site: site, direct: direct));
      expect(state.siteRules.map((r) => r.site), ['2001:db8::2', site]);
      final rules = launchConfig(calls.last)['route']['rules'] as List;
      final sniffIndex = rules.indexWhere((r) => r['action'] == 'sniff');
      final preSniffDirectIps = rules
          .sublist(0, sniffIndex)
          .where((r) => r['clash_mode'] == 'Rule' && r['ip_cidr'] != null)
          .single['ip_cidr'];
      expect(
        preSniffDirectIps,
        direct ? ['$full/128', '2001:db8::2/128'] : ['2001:db8::2/128'],
      );
      final ips = rules
          .sublist(sniffIndex + 1)
          .where((r) => r['ip_cidr'] != null);
      expect(ips, hasLength(2));
      expect(
        ips.singleWhere((r) => r['ip_cidr'] == '$site/128')['outbound'],
        direct ? directTag : proxyTag,
      );
    }
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.siteRules.map((r) => r.site), ['2001:db8::2', full]);
    expect(reloaded.siteRules.last.direct, isTrue);
  });

  test('广告拦截: 重新加载后保留, 磁贴配置跟着更新, 连接中切换才重载', () async {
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
    expect(calls.map((c) => c.method), ['start']);
    final config = launchConfig(starts().single);
    expect(config['inbounds'].first['include_package'], contains('app.demo'));
    expect(jsonEncode(config['route']), contains('demo.example'));
    expect(jsonEncode(config['route']), contains('ads-all'));
  });

  test('启动期间删光节点，启动结束后会停止并清除磁贴配置', () async {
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
    expect(calls.map((c) => c.method), ['clearConfig', 'stop']);
  });

  test('重载尚未发出 starting 时继续改设置，不并发启动也不丢最后一次修改', () async {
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
    final server = await localApi();
    final applied = <String, Object?>{};
    server.listen((r) async {
      final body = await utf8.decodeStream(r);
      if (body.isNotEmpty) applied[r.uri.path] = jsonDecode(body);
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
    // 不连接也要保存一次, 升级后磁贴才会用上新版的配置.
    expect(calls.map((c) => c.method), contains('saveConfig'));
  });

  test('首次打开时排除国内应用, 只做一次; 仅选中的名单不动', () async {
    Future<List<Object>> open(Map<String, Object> saved) async {
      SharedPreferences.setMockInitialValues(saved);
      installed = [
        for (final app in ['com.tencent.mm', 'org.chat'])
          {'package': app, 'label': app, 'system': false},
      ];
      final state = await AppState.load();
      addTearDown(state.dispose);
      await state.launched();
      return [state.appScope, ...state.scopedApps];
    }

    expect(await open({}), [AppScope.exclude, 'com.tencent.mm']);
    expect(
      await open({
        'app_scope': 'exclude',
        'scoped_apps': ['org.game'],
      }),
      [AppScope.exclude, 'org.game', 'com.tencent.mm'],
    );
    expect(
      await open({
        'app_scope': 'all',
        'scoped_apps': ['org.old'],
      }),
      [AppScope.exclude, 'com.tencent.mm'],
    );
    expect(
      await open({
        'app_scope': 'include',
        'scoped_apps': ['org.chat'],
      }),
      [AppScope.include, 'org.chat'],
    );

    SharedPreferences.setMockInitialValues({});
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.launched();
    await state.setAppScope(AppScope.all, {});
    final reloaded = await AppState.load();
    addTearDown(reloaded.dispose);
    await reloaded.launched();
    expect(reloaded.appScope, AppScope.all);
  });

  test('打开时已经连着, 不重新连接', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com');
    await state.setConnectOnLaunch(true);
    statusSink.success('started');
    await pumpEventQueue();
    await state.launched();
    expect(starts(), isEmpty);
  });

  test('自动换节点按 ID 同步，同名也能区分，不清除已接收的流量', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    await state.importText('hy2://a@x.com#JP\nhy2://b@y.com#JP');
    final [a, b] = state.nodes;
    statusSink.success('started');
    statusSink.success({'auto': a.id});
    sample(1, 2, 5, 7);
    await pumpEventQueue();
    expect(state.autoPick?.id, a.id);
    statusSink.success({'auto': b.id});
    await pumpEventQueue();
    expect(state.autoPick?.id, b.id);
    expect(state.traffic.value.history.single, (up: 1, down: 2));
    expect(state.traffic.value.total, (up: 5, down: 7));
    statusSink.success('stopped');
    await pumpEventQueue();
    expect(state.autoPick, isNull);
  });

  test('服务给的是跨重载绝对总量，重开界面和重复快照不重复累加', () async {
    final state = await AppState.load();
    statusSink.success('started');
    sample(0, 0, 1000, 3000);
    statusSink.success('starting');
    statusSink.success('started');
    sample(30, 10, 1030, 3010);
    await pumpEventQueue();
    expect(state.traffic.value.total, (up: 1030, down: 3010));
    state.dispose();
    await pumpEventQueue();

    final reopened = await AppState.load();
    addTearDown(reopened.dispose);
    statusSink.success('started');
    sample(0, 0, 1030, 3010);
    sample(0, 0, 1030, 3010);
    await pumpEventQueue();
    expect(reopened.traffic.value.total, (up: 1030, down: 3010));
    statusSink.success('stopping');
    statusSink.success('stopped');
    sample(0, 0, 1030, 3010);
    await pumpEventQueue();
    expect(reopened.traffic.value.total, (up: 0, down: 0));
    expect(reopened.traffic.value.history, isEmpty);
  });

  test('只在查看流量去向时订阅事件，退出再看不带入已结束的流量', () async {
    var opened = 0, closed = 0;
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/flows'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          opened++;
          sink.success([
            {
              'site': 'short.example',
              'outbound': 'n1',
              'rule': '',
              'bytes': 90,
            },
          ]);
          sink.success([
            {
              'site': 'short.example',
              'outbound': 'n1',
              'rule': 'clash_mode=Global',
              'bytes': 35,
            },
          ]);
        },
        onCancel: (_) => closed++,
      ),
    );
    final state = await AppState.load();
    addTearDown(state.dispose);
    await pumpEventQueue();
    statusSink.success('started');
    await pumpEventQueue();
    expect(opened, 0);
    for (var i = 1; i <= 2; i++) {
      final batches = await state.flows().take(2).toList();
      expect(batches.first.single.bytes, 90);
      expect(batches.last.single.bytes, 125);
      expect(batches.last.single.nodeId, 'n1');
      await pumpEventQueue();
      expect((opened, closed), (i, i));
    }
  });

  test('清空应用数据后没有开机偏好，启动时仍要关闭系统里的开机接收器', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    expect(state.connectOnBoot, isFalse);
    expect(systemCalls.single.method, 'setConnectOnBoot');
    expect(systemCalls.single.arguments, isFalse);
  });

  test('开机连接和从最近任务隐藏: 交给系统, 隐藏在下次打开时重新应用', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    systemCalls.clear();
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
    expect(systemCalls.map((call) => (call.method, call.arguments)), [
      ('setConnectOnBoot', true),
      ('setHiddenFromRecents', true),
    ]);
  });

  test('用户关过开机启动，重新打开也会校正系统里残留的启用状态', () async {
    SharedPreferences.setMockInitialValues({'connect_on_boot': false});
    final state = await AppState.load();
    addTearDown(state.dispose);
    expect(state.connectOnBoot, isFalse);
    expect(systemCalls.single.method, 'setConnectOnBoot');
    expect(systemCalls.single.arguments, isFalse);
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
  Future<List<String>> serveDelays(Future<void> gate) async {
    final server = await localApi();
    final requests = <String>[];
    server.listen((request) async {
      if (request.uri.path.endsWith('/delay')) {
        requests.add(request.uri.path);
        await gate;
        request.response.write('{"delay":42}');
      }
      await request.response.close();
    });
    return requests;
  }

  group('冷启动后第一次测速', () {
    late Completer<void> starting;
    late List<String> requests;

    Future<AppState> loadCold() async {
      requests = await serveDelays(Future.value());
      SharedPreferences.setMockInitialValues({
        'nodes': jsonEncode([
          Node(
            id: 'n',
            name: 'A',
            outbound: const Hysteria2Fields(server: 'node.example').applyTo({}),
          ),
        ]),
      });
      starting = Completer<void>();
      messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'startTest') await starting.future;
        return null;
      });
      final state = await AppState.load();
      addTearDown(state.dispose);
      return state;
    }

    test('冷启动时不重复测速，两类测试共用一个临时内核', () async {
      final state = await loadCold();
      final delays = state.testDelays();
      final repeated = state.testDelays();
      final exits = state.testExits();
      await pumpEventQueue();
      final busy = state.testing && state.testingExits;
      starting.complete();
      await Future.wait([delays, repeated, exits]);
      expect(busy, isTrue);
      expect(requests, ['/proxies/n/delay']);
      expect(calls.map((c) => c.method), ['startTest', 'stopTest']);
      expect(state.delays, {'n': 42});
      expect(state.exits, {'n': null});
      expect(state.testing || state.testingExits, isFalse);
    });

    test('打开时 VPN 已连接，首条状态晚到也能使用正在运行的内核测速', () async {
      messenger.setMockStreamHandler(
        const EventChannel('kite/vpn/status'),
        MockStreamHandler.inline(onListen: (_, sink) => statusSink = sink),
      );
      final state = await loadCold();
      final delays = state.testDelays();
      await pumpEventQueue();
      expect(calls, isEmpty);
      statusSink.success('started');
      await delays;
      expect(calls, isEmpty);
      expect(requests, ['/proxies/n/delay']);
      expect(state.delays, {'n': 42});
      expect(state.testing, isFalse);
    });

    test('临时内核启动期间 VPN 已开始连接，旧结果不再使用', () async {
      final state = await loadCold();
      final delays = state.testDelays();
      await pumpEventQueue();
      statusSink.success('starting');
      await pumpEventQueue();
      starting.complete();
      await delays;
      expect(calls.map((c) => c.method), ['startTest', 'stopTest']);
      expect(state.delays, isEmpty);
      expect(state.testing, isFalse);
    });

    test('剩余节点为零时不启动空的测速内核', () async {
      final state = await loadCold();
      await state.removeNode('n');
      await state.testDelays();
      expect(calls.map((c) => c.method), ['clearConfig']);
      expect(state.testing, isFalse);
    });
  });

  test('未连接时同时测延迟和出口, 共用一个测试内核, 都测完才关, 连接后结果保留', () async {
    final gate = Completer<void>();
    await serveDelays(gate.future);
    final state = await AppState.load();
    await pumpEventQueue();
    await state.importText('hy2://a@x.com');
    final id = state.nodes.single.id;
    calls.clear();

    final delays = state.testDelays();
    // 本机测试服务不提供 CONNECT，出口会以失败结束。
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

  test('网速仅通知流量卡片，曲线滑动保留最近 60 个点，断开时清空', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    statusSink.success('started');
    await pumpEventQueue();
    var pageChanges = 0;
    var trafficChanges = 0;
    state.addListener(() => pageChanges++);
    state.traffic.addListener(() => trafficChanges++);
    for (var i = 0; i <= trafficHistoryLength; i++) {
      sample(i, 0, i * (i + 1) ~/ 2, 0);
    }
    await pumpEventQueue();
    expect(trafficChanges, trafficHistoryLength + 1);
    expect(pageChanges, 0);
    expect(state.traffic.value.history.map((item) => item.up), [
      for (var i = 1; i <= trafficHistoryLength; i++) i,
    ]);
    expect(state.traffic.value.total.up, 60 * 61 ~/ 2);
    statusSink.success('stopped');
    await pumpEventQueue();
    expect(state.traffic.value.history, isEmpty);
  });

  test('流量曲线装满 60 个零速点且总量不变时静置短路，不重复分配列表或通知重绘', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    statusSink.success('started');
    await pumpEventQueue();

    var trafficChanges = 0;
    state.traffic.addListener(() => trafficChanges++);

    // 先产生一笔真实流量，再连续推送 60 个零速样本把旧非零点滑出窗口。
    sample(128, 256, 128, 256);
    for (var i = 0; i < trafficHistoryLength; i++) {
      sample(0, 0, 128, 256);
    }
    await pumpEventQueue();
    expect(trafficChanges, trafficHistoryLength + 1);
    final settledHistory = state.traffic.value.history;
    expect(settledHistory, hasLength(trafficHistoryLength));
    expect(settledHistory.every((p) => p == (up: 0, down: 0)), isTrue);

    // 此后持续静置：不再触发通知，也不再分配新的 List<Traffic>。
    for (var i = 0; i < 20; i++) {
      sample(0, 0, 128, 256);
    }
    await pumpEventQueue();
    expect(trafficChanges, trafficHistoryLength + 1);
    expect(identical(state.traffic.value.history, settledHistory), isTrue);

    // 若重开快照带来新的累计总量（即便当前瞬时速度为 0），仍正常同步总量。
    sample(0, 0, 512, 1024);
    await pumpEventQueue();
    expect(trafficChanges, trafficHistoryLength + 2);
    expect(state.traffic.value.total, (up: 512, down: 1024));

    // 恢复流量后立即继续推进曲线。
    sample(64, 32, 576, 1056);
    await pumpEventQueue();
    expect(trafficChanges, trafficHistoryLength + 3);
    expect(state.traffic.value.history.last, (up: 64, down: 32));
  });

  test('nodeById 与 autoPick 全程保持 O(1) 哈希索引与节点列表严格同步', () async {
    final state = await AppState.load();
    addTearDown(state.dispose);
    expect(state.nodeById(null), isNull);
    expect(state.nodeById('missing'), isNull);

    await state.importText('hy2://a@x.com#one\nhy2://b@y.com#two');
    final [one, two] = state.nodes;
    expect(state.nodeById(one.id), same(one));
    expect(state.nodeById(two.id), same(two));

    statusSink.success('started');
    statusSink.success({'auto': two.id});
    await pumpEventQueue();
    expect(state.autoPick, same(two));

    final renamed = Node(id: two.id, name: 'two-v2', outbound: two.outbound);
    await state.saveNode(renamed);
    expect(state.nodeById(two.id)?.name, 'two-v2');
    expect(state.autoPick?.name, 'two-v2');

    await state.removeNode(two.id);
    expect(state.nodeById(two.id), isNull);
    expect(state.autoPick, isNull);
    expect(state.nodeById(one.id), same(one));
  });

  test('冷启动 AppState.load 并行派发开机同步、最近任务隐藏与更新状态恢复', () async {
    SharedPreferences.setMockInitialValues({
      'clash_secret': 'fixed-secret',
      'connect_on_boot': true,
      'hidden_from_recents': true,
      'latest_release': jsonEncode({
        'tag_name': 'v2.0.0',
        'body': '- 新版公告',
        'assets': [
          {
            'name': 'kite-v2.0.0.apk',
            'size': 4,
            'digest': 'sha256:c9795f637869f841b490cb3608a669ad05fe47369dc0f93209e83356cd65f835',
          },
        ],
      }),
    });

    final bootGate = Completer<void>();
    final recentsGate = Completer<void>();
    final versionGate = Completer<void>();
    final started = <String>[];

    messenger.setMockMethodCallHandler(const MethodChannel('kite/system'), (
      call,
    ) async {
      started.add(call.method);
      if (call.method == 'setConnectOnBoot') await bootGate.future;
      if (call.method == 'setHiddenFromRecents') await recentsGate.future;
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'versions') {
        started.add('versions');
        await versionGate.future;
        return {'app': '1.0.0', 'core': '1.14.12'};
      }
      return null;
    });

    final loading = AppState.load();
    await pumpEventQueue();
    // 三项跨通道初始化必须同时在途，不能串行互等。
    expect(
      started,
      containsAll(['setConnectOnBoot', 'setHiddenFromRecents', 'versions']),
    );

    bootGate.complete();
    recentsGate.complete();
    versionGate.complete();
    final state = await loading;
    addTearDown(state.dispose);
    expect(state.availableUpdate?.version, '2.0.0');
  });

  test('InstalledApps 会话内缓存应用列表与图标，失败时清除缓存支持重试', () async {
    var listCalls = 0;
    final iconCalls = <String, int>{};
    var failList = true;
    var failIcon = true;

    messenger.setMockMethodCallHandler(const MethodChannel('kite/apps'), (
      call,
    ) async {
      if (call.method == 'list') {
        listCalls++;
        if (failList) {
          throw PlatformException(code: 'ERR', message: 'busy');
        }
        return [
          {'package': 'com.tencent.mm', 'label': '微信', 'system': false},
          {'package': 'org.chat', 'label': 'Chat', 'system': false},
        ];
      }
      if (call.method == 'icon') {
        final pkg = call.arguments as String;
        iconCalls[pkg] = (iconCalls[pkg] ?? 0) + 1;
        if (failIcon && pkg == 'org.chat') {
          throw PlatformException(code: 'ERR', message: 'decode failed');
        }
        return Uint8List.fromList([pkg.length]);
      }
      return null;
    });

    final state = await AppState.load();
    addTearDown(state.dispose);

    // 首次获取失败后不缓存错误，恢复后重试成功并命中会话缓存。
    await expectLater(state.installedApps(), throwsA(isA<PlatformException>()));
    expect(listCalls, 1);

    failList = false;
    await state.launched(); // 内部 _excludeDomesticApps 会调用 installedApps()
    final first = await state.installedApps();
    final second = await state.installedApps();
    expect(listCalls, 2);
    expect(identical(first, second), isTrue);
    expect(state.scopedApps, contains('com.tencent.mm'));

    // 图标按包名缓存；失败的包名可重试，成功后并发与重复访问均零平台调用。
    await expectLater(
      state.appIcon('org.chat'),
      throwsA(isA<PlatformException>()),
    );
    expect(iconCalls['org.chat'], 1);

    failIcon = false;
    final icons = await Future.wait([
      state.appIcon('org.chat'),
      state.appIcon('org.chat'),
      state.appIcon('com.tencent.mm'),
    ]);
    final cachedChatIcon = await state.appIcon('org.chat');
    expect(iconCalls['org.chat'], 2);
    expect(iconCalls['com.tencent.mm'], 1);
    expect(identical(icons[0], cachedChatIcon), isTrue);
    expect(icons[2], Uint8List.fromList(['com.tencent.mm'.length]));
  });

  test('快速连续点击 连接 -> 断开 -> 连接 严格串行，断开会作废尚未发出的连接请求', () async {
    final saveGate = Completer<void>();
    final saveEntered = Completer<void>();
    final stopGate = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') return null;
      calls.add(call);
      if (call.method == 'saveConfig' && !saveEntered.isCompleted) {
        saveEntered.complete();
        await saveGate.future;
      }
      if (call.method == 'stop' && !stopGate.isCompleted) {
        await stopGate.future;
      }
      return null;
    });

    final state = await AppState.load();
    addTearDown(state.dispose);
    final importing = state.importText('hy2://a@x.com');
    await saveEntered.future;

    // saveConfig 占用队列期间用户连点「连接」又立即点「断开」，放行后不应启动 VPN。
    final cancelledConnect = state.connect();
    final firstStop = state.disconnect();
    saveGate.complete();
    stopGate.complete();
    await Future.wait([importing, cancelledConnect, firstStop]);
    expect(starts(), isEmpty);

    // 已连接下点「断开」紧接着点「连接」，第二次 start 必须等 stop 完成后才发出。
    calls.clear();
    statusSink.success('started');
    await pumpEventQueue();
    final secondStopGate = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'checkConfig') return null;
      calls.add(call);
      if (call.method == 'stop') {
        statusSink.success('stopping');
        await secondStopGate.future;
        statusSink.success('stopped');
      }
      return null;
    });
    final stopping = state.disconnect();
    final reconnecting = state.connect();
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['stop']);
    secondStopGate.complete();
    await Future.wait([stopping, reconnecting]);
    expect(calls.map((c) => c.method), ['stop', 'start']);
  });

  test('切模式或选节点途中 VPN 断开不抛残留连接异常，迟到 AutoSelection 与失效选中项均安全兜底', () async {
    // 指向不存在端口模拟内核刚在 saveConfig 期间退出。
    final closedServer = await HttpServer.bind('127.0.0.1', 0);
    final deadPort = closedServer.port;
    await closedServer.close(force: true);
    HttpOverrides.global = _LocalApi(deadPort);
    addTearDown(() => HttpOverrides.global = null);

    SharedPreferences.setMockInitialValues({'selected': 'ghost-node'});
    final state = await AppState.load();
    addTearDown(state.dispose);
    // 冷启动发现偏好里的选中节点已不存在时立即回退 auto。
    expect(state.selected, autoTag);

    await state.importText('hy2://a@x.com#one');
    final id = state.nodes.single.id;
    // 选择不存在的节点 ID 时安全回退 autoTag。
    await state.select('non-existent');
    expect(state.selected, autoTag);

    statusSink.success('started');
    await pumpEventQueue();
    var notifications = 0;
    state.addListener(() => notifications++);
    statusSink.success({'auto': id});
    statusSink.success({'auto': id}); // 相同 ID 不重复通知。
    await pumpEventQueue();
    expect(state.autoPick?.id, id);
    expect(notifications, 1);

    // saveConfig 执行期间状态变为 stopped，后续不再请求已关闭的 clash_api。
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'saveConfig') {
        statusSink.success('stopped');
      }
      return null;
    });
    await state.setMode(RouteMode.global);
    expect(state.mode, RouteMode.global);
    expect(state.autoPick, isNull);

    // 未连接状态下迟到的 AutoSelection 事件不会污染 autoPick。
    statusSink.success({'auto': id});
    await pumpEventQueue();
    expect(state.autoPick, isNull);
  });

  test('损坏的更新缓存启动时自愈清除', () async {
    SharedPreferences.setMockInitialValues({
      'clash_secret': 'fixed',
      'latest_release': '{broken-json',
    });
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'versions') {
        return {'app': '0.6.4', 'core': '1.14.12'};
      }
      return null;
    });
    final state = await AppState.load();
    addTearDown(state.dispose);
    expect(state.availableUpdate, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('latest_release'), isFalse);
  });
}
