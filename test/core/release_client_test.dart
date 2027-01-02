import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/release_client.dart';

String _release(String tag) =>
    '{"tag_name":"$tag","body":"公告","html_url":"https://other.example/",'
    '"assets":[{"name":"other.apk","size":1},'
    '{"name":"kite-$tag.apk","size":4,"digest":"sha256:ab",'
    '"browser_download_url":"https://other.example/"}]}';

void main() {
  test('按数值比较版本，安装包只取 Kite 仓库的附件', () {
    final release = parseRelease(_release('v0.10.0'), '0.9.9')!;
    expect(release.version, '0.10.0');
    expect(
      release.apk.toString(),
      'https://github.com/git-yafaya/kite/releases/download/v0.10.0/kite-v0.10.0.apk',
    );
    expect(release.size, 4);
    expect(release.digest, 'ab');
    expect(release.notice, '公告');
    expect(parseRelease(_release('v0.1.0'), '0.1.0'), isNull);
    expect(parseRelease(_release('0.1.0'), '0.2.0'), isNull);
    expect(parseRelease(_release('v0.2.0'), '0.3.0-beta.1'), isNull);
    expect(parseRelease(_release('v0.3.0'), '0.3.0-beta.1'), isNotNull);
  });

  test('不把无法解析或缺少安装包的发布当成最新版本', () {
    for (final response in [
      '{}',
      _release('nightly'),
      '{"tag_name":"v0.2.0","body":"公告","assets":[]}',
      '<html>',
    ]) {
      expect(() => parseRelease(response, '0.1.0'), throwsFormatException);
    }
  });

  group('下载安装包', () {
    late HttpServer server;
    late File target;
    final ranges = <String?>[];
    var supportsRange = true;
    // sha256('apk!')
    const digest =
        'c9795f637869f841b490cb3608a669ad05fe47369dc0f93209e83356cd65f835';

    AppRelease release() => (
      version: '9.9.9-test.$pid',
      apk: Uri.http('127.0.0.1:${server.port}', '/kite.apk'),
      size: 4,
      digest: digest,
      notice: '',
    );

    setUp(() async {
      ranges.clear();
      supportsRange = true;
      target = File('${Directory.systemTemp.path}/kite-9.9.9-test.$pid.apk');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        // 与 GitHub 一样先跳转一次，续传位置要跟着带过去。
        if (request.uri.path == '/kite.apk') {
          await request.response.redirect(Uri.parse('/file'));
          return;
        }
        final range = request.headers.value('range');
        ranges.add(range);
        final offset = range == null || !supportsRange
            ? 0
            : int.parse(range.substring(6, range.length - 1));
        if (ranges.length == 1) {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.write('HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nap');
          await socket.close();
          return;
        }
        final body = 'apk!'.substring(offset);
        request.response
          ..statusCode = offset > 0 ? HttpStatus.partialContent : HttpStatus.ok
          ..contentLength = body.length
          ..write(body);
        await request.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      if (target.existsSync()) target.deleteSync();
    });

    Future<void> interrupted() => expectLater(
      downloadRelease(release(), (_) {}),
      throwsA(isA<UpdateException>()),
    );

    test('中断后接着下载，下载完整后不再请求', () async {
      await interrupted();
      expect(target.readAsStringSync(), 'ap');
      final progress = <int>[];
      final file = await downloadRelease(release(), progress.add);
      expect(file.readAsStringSync(), 'apk!');
      expect(ranges, [null, 'bytes=2-']);
      expect(progress, [100]);
      await downloadRelease(release(), (_) {});
      expect(ranges, hasLength(2));
    });

    test('服务器不支持续传时从头写', () async {
      await interrupted();
      supportsRange = false;
      final file = await downloadRelease(release(), (_) {});
      expect(file.readAsStringSync(), 'apk!');
    });

    test('内容不对时删掉重来，不会一直拿坏包安装', () async {
      target.writeAsStringSync('bad!');
      await expectLater(
        downloadRelease(release(), (_) {}),
        throwsA(isA<UpdateException>()),
      );
      expect(target.existsSync(), isFalse);
    });

    test('传输中途静默超时仍落盘已收字节并关闭句柄，重试可无缝续传且进度去重', () async {
      // 200 字节正文：每 1 字节仅为 0.5%，连续两块落入同一整数百分比时不应重复通知。
      final payload = 'a' * 100 + 'b' * 100;
      final payloadDigest = '${sha256.convert(utf8.encode(payload))}';
      final stallServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => stallServer.close(force: true));
      final stall = Completer<void>();
      addTearDown(() {
        if (!stall.isCompleted) stall.complete();
      });
      var attempt = 0;
      final seenRanges = <String?>[];
      stallServer.listen((request) async {
        seenRanges.add(request.headers.value('range'));
        request.response.bufferOutput = false;
        if (++attempt == 1) {
          request.response.contentLength = payload.length;
          request.response.write(payload.substring(0, 100));
          await request.response.flush();
          await stall.future;
        } else {
          request.response
            ..statusCode = HttpStatus.partialContent
            ..contentLength = 100;
          // 先分两次各发 1 字节（总进度 101/200=50%，102/200=51%），再发两个 0.5% 块。
          request.response.write('b');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
          request.response.write('b');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
          request.response.write('b');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
          request.response.write(payload.substring(103));
          await request.response.close();
        }
      });

      final customRelease = (
        version: '9.9.9-stall.$pid',
        apk: Uri.http('127.0.0.1:${stallServer.port}', '/file'),
        size: payload.length,
        digest: payloadDigest,
        notice: '',
      );
      final customFile = File(
        '${Directory.systemTemp.path}/kite-9.9.9-stall.$pid.apk',
      );
      addTearDown(() {
        if (customFile.existsSync()) customFile.deleteSync();
      });

      await expectLater(
        downloadRelease(
          customRelease,
          (_) {},
          idleTimeout: const Duration(milliseconds: 60),
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(customFile.lengthSync(), 100);

      final progress = <int>[];
      final done = await downloadRelease(customRelease, progress.add);
      expect(done.readAsStringSync(), payload);
      expect(seenRanges, [null, 'bytes=100-']);
      // 101->50%, 102->51%, 103->51%(去重跳过), 200->100%。
      expect(progress, [50, 51, 100]);
    });

    test('残留超长文件、HTTP 416 或错误 Content-Range 均清理坏半截包并可在重试时恢复', () async {
      for (final mode in ['oversized', '416', 'bad-range']) {
        final edgeServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => edgeServer.close(force: true));
        var calls = 0;
        final seenRanges = <String?>[];
        edgeServer.listen((request) async {
          seenRanges.add(request.headers.value('range'));
          if (++calls == 1 && mode != 'oversized') {
            if (mode == '416') {
              request.response.statusCode =
                  HttpStatus.requestedRangeNotSatisfiable;
            } else {
              request.response
                ..statusCode = HttpStatus.partialContent
                ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-3/4')
                ..write('apk!');
            }
          } else {
            request.response.write('apk!');
          }
          await request.response.close();
        });
        final edgeFile = File(
          '${Directory.systemTemp.path}/kite-9.9.9-$mode.$pid.apk',
        )..writeAsStringSync(mode == 'oversized' ? 'oversized-stale-apk' : 'ap');
        addTearDown(() {
          if (edgeFile.existsSync()) edgeFile.deleteSync();
        });
        final edgeRelease = (
          version: '9.9.9-$mode.$pid',
          apk: Uri.http('127.0.0.1:${edgeServer.port}', '/file'),
          size: 4,
          digest: digest.toUpperCase(),
          notice: '公告',
        );
        final parsed = parseRelease(
          jsonEncode({
            'tag_name': 'v9.9.9-$mode.$pid',
            'body': '公告',
            'assets': [
              {
                'name': 'kite-v9.9.9-$mode.$pid.apk',
                'size': 4,
                'digest': 'sha256:${digest.toUpperCase()}',
              },
            ],
          }),
          '0.1.0',
        )!;
        expect(parsed.digest, digest);

        if (mode == 'oversized') {
          final recovered = await downloadRelease(edgeRelease, (_) {});
          expect(recovered.readAsStringSync(), 'apk!');
          expect(seenRanges, [null]);
        } else {
          await expectLater(
            downloadRelease(edgeRelease, (_) {}),
            throwsA(isA<UpdateException>()),
          );
          expect(edgeFile.existsSync(), isFalse);

          final retried = await downloadRelease(edgeRelease, (_) {});
          expect(retried.readAsStringSync(), 'apk!');
          expect(seenRanges, ['bytes=2-', null]);
        }
      }
    });
  });
}
