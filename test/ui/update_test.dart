import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/state/app_state.dart';
import 'package:kite/ui/about_page.dart';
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
    expect(name, HttpHeaders.acceptHeader);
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

void main() {
  testWidgets('手动检查，失败能重试，只有用户点按才打开发布页', (tester) async {
    final github = _GitHub();
    final old = HttpOverrides.current;
    HttpOverrides.global = github;
    addTearDown(() => HttpOverrides.global = old);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('kite/vpn/status'),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success('stopped')),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('kite/vpn'),
      (_) async => {'app': '0.1.0', 'core': '1.14.11'},
    );
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(const MethodChannel('kite/system'), (
      call,
    ) async {
      // 加载时也会同步系统开关, 这里只统计打开发布页.
      if (call.method == 'openRelease') calls.add(call);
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
    github.responses.add(Future.value(_Response(404, '')));
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法获取版本信息'), findsOneWidget);
    expect(
      github.urls.single.toString(),
      'https://api.github.com/repos/git-yafaya/kite/releases/latest',
    );
    github.responses.add(Future.value(_Response(200, '{"tag_name":"v0.1.0"}')));
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('已是最新版本'), findsOneWidget);
    final next = Completer<HttpClientResponse>();
    github.responses.add(next.future);
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    next.complete(_Response(200, '{"tag_name":"v0.2.0"}'));
    await tester.pumpAndSettle();
    expect(find.text('0.2.0'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('查看新版本'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'openRelease');
    expect(
      calls.single.arguments,
      'https://github.com/git-yafaya/kite/releases/tag/v0.2.0',
    );
  });
}
