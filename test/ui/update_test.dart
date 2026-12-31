import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/about_page.dart';
import 'package:kite/ui/home_page.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GitHub extends HttpOverrides {
  final urls = <Uri>[];
  final responses = <Future<HttpClientResponse>>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client extends Fake implements HttpClient {
  _Client(this.github);

  final _GitHub github;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    github.urls.add(url);
    return _Request(github.responses.removeAt(0));
  }

  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    expectSync(name, HttpHeaders.acceptHeader);
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);
  final Future<HttpClientResponse> response;
  @override
  final headers = _Headers();
  @override
  Future<HttpClientResponse> close() => response;
}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.statusCode, this.body);
  @override
  final int statusCode;
  final String body;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

String _release(String tag) =>
    '{"tag_name":"$tag","body":"- 新版公告",'
    '"assets":[{"name":"kite-$tag.apk","size":4,'
    '"digest":"sha256:c9795f637869f841b490cb3608a669ad05fe47369dc0f93209e83356cd65f835"}]}';

void main() {
  testWidgets('手动检查，失败能重试，只有用户点按才安装新版本', (tester) async {
    final github = _GitHub();
    final old = HttpOverrides.current;
    HttpOverrides.global = github;
    addTearDown(() => HttpOverrides.global = old);
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink status;
    final calls = <MethodCall>[];
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          status = sink;
          sink.success('stopped');
        },
      ),
    );
    messenger.setMockMethodCallHandler(const MethodChannel('kite/vpn'), (
      call,
    ) async {
      if (call.method == 'stop') calls.add(call);
      return call.method == 'versions'
          ? {'app': '0.1.0', 'core': '1.14.11'}
          : null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/apps'),
      (_) async => const <Object>[],
    );
    messenger.setMockMethodCallHandler(const MethodChannel('kite/system'), (
      call,
    ) async {
      // 加载时也会同步系统开关, 这里只统计断开和安装.
      if (call.method == 'installApk') calls.add(call);
      return true;
    });
    SharedPreferences.setMockInitialValues({});
    final state = await AppState.load();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: AboutPage(state: state),
      ),
    );
    await tester.pumpAndSettle();
    expect(github.urls, isEmpty);
    expect(find.text('更新公告'), findsOneWidget);
    expect(find.text('v0.1.0（2026-12-27）'), findsOneWidget);
    github.responses.add(Future.value(_Response(404, '')));
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法获取版本信息'), findsOneWidget);
    expect(
      github.urls.single.toString(),
      'https://api.github.com/repos/git-yafaya/kite/releases/latest',
    );
    github.responses.add(Future.value(_Response(200, _release('v0.1.0'))));
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('已是最新版本'), findsOneWidget);
    final next = Completer<HttpClientResponse>();
    github.responses.add(next.future);
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    next.complete(_Response(200, _release('v99.0.0')));
    await tester.pumpAndSettle();
    expect(find.text('99.0.0'), findsOneWidget);
    expect(find.text('v99.0.0'), findsOneWidget);
    expect(find.text('新版公告'), findsOneWidget);
    expect(calls, isEmpty);

    github.responses.add(Future.value(_Response(503, '')));
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(find.text('下载失败（HTTP 503）'), findsOneWidget);
    expect(calls, isEmpty);

    // 已下载完整的安装包直接安装；在后台时等回到 Kite，先断开再打开安装界面。
    final apk = File('${Directory.systemTemp.path}/kite-99.0.0.apk')
      ..writeAsStringSync('apk!');
    addTearDown(apk.deleteSync);
    status.success('started');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    // 核对安装包要真实读文件，轮流让出时间给文件读写和界面。
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
    }

    await tester.tap(find.text('立即更新'));
    await settle();
    expect(calls, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle();
    expect([for (final call in calls) call.method], ['stop', 'installApk']);
    expect(calls.last.arguments, apk.path);
    expect(find.text('99.0.0'), findsOneWidget);
  });

  testWidgets('打开时自动检查，一天内不重复，重开后保留结果，升级后不再提示', (tester) async {
    final github = _GitHub();
    final old = HttpOverrides.current;
    HttpOverrides.global = github;
    addTearDown(() => HttpOverrides.global = old);
    var installed = '0.1.0';
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (call) async => call.method == 'versions'
          ? {'app': installed, 'core': '1.14.11'}
          : null,
    );
    SharedPreferences.setMockInitialValues({});
    Future<AppState> open() async {
      final state = await AppState.load();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: lightTheme,
          home: HomePage(state: state),
        ),
      );
      await tester.pumpAndSettle();
      return state;
    }

    Future<void> comeBack() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    // 失败时不提示，回到 Kite 再试。
    github.responses.add(Future.value(_Response(503, '')));
    var state = await open();
    expect(github.urls, hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
    github.responses.add(Future.value(_Response(200, _release('v0.2.0'))));
    await comeBack();
    expect(github.urls, hasLength(2));
    expect(state.availableUpdate!.version, '0.2.0');

    await comeBack();
    state = await open();
    expect(github.urls, hasLength(2));
    expect(state.availableUpdate!.version, '0.2.0');

    installed = '0.2.0';
    state = await open();
    expect(state.availableUpdate, isNull);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      'release_checked_at',
      DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch,
    );
    github.responses.add(Future.value(_Response(200, _release('v0.3.0'))));
    await comeBack();
    expect(state.availableUpdate!.version, '0.3.0');
  });
}
