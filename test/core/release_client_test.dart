import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/release_client.dart';

String _release(String tag) =>
    '{"tag_name":"$tag","body":"公告","html_url":"https://other.example/",'
    '"assets":[{"name":"other.apk","size":1},'
    '{"name":"kite-$tag.apk","size":4,'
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

  test('下载中断后重试会重新下载，下载完整后不再请求', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      if (requests == 1) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nap');
        await socket.close();
        return;
      }
      request.response
        ..contentLength = 4
        ..write('apk!');
      await request.response.close();
    });
    final release = (
      version: '9.9.9-test.$pid',
      apk: Uri.http('127.0.0.1:${server.port}', '/kite.apk'),
      size: 4,
      notice: '',
    );
    final target = File(
      '${Directory.systemTemp.path}/kite-${release.version}.apk',
    );
    addTearDown(target.deleteSync);

    await expectLater(
      downloadRelease(release, (_) {}),
      throwsA(isA<UpdateException>()),
    );
    final progress = <int>[];
    final file = await downloadRelease(release, progress.add);
    expect(file.readAsStringSync(), 'apk!');
    expect(progress.last, 100);
    await downloadRelease(release, (_) {});
    expect(requests, 2);
  });
}
