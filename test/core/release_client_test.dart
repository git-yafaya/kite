import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/release_client.dart';

void main() {
  test('按数值比较版本，发布页只取 Kite 仓库的标签', () {
    final release = parseRelease(
      '{"tag_name":"v0.10.0","html_url":"https://other.example/"}',
      '0.9.9',
    )!;
    expect(release.version, '0.10.0');
    expect(
      release.page.toString(),
      'https://github.com/git-yafaya/kite/releases/tag/v0.10.0',
    );
    expect(parseRelease('{"tag_name":"v0.1.0"}', '0.1.0'), isNull);
    expect(parseRelease('{"tag_name":"0.1.0"}', '0.2.0'), isNull);
    expect(parseRelease('{"tag_name":"v0.2.0"}', '0.3.0-beta.1'), isNull);
    expect(parseRelease('{"tag_name":"v0.3.0"}', '0.3.0-beta.1'), isNotNull);
  });

  test('不把缺失或无法解析的标签当成最新版本', () {
    for (final response in ['{}', '{"tag_name":"nightly"}', '<html>']) {
      expect(() => parseRelease(response, '0.1.0'), throwsFormatException);
    }
  });
}
