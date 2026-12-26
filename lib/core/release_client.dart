// 仅在用户点按时检查 GitHub 正式版。下载交给浏览器，不访问节点或订阅数据。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';

const _repo = 'git-yafaya/kite';
final _latest = Uri.https('api.github.com', '/repos/$_repo/releases/latest');

typedef AppRelease = ({String version, Uri page});

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
}

AppRelease? parseRelease(String body, String installed) {
  final data = jsonDecode(body);
  if (data case {'tag_name': final String tag}) {
    final version = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
    if (version <= Version.parse(installed)) return null;
    return (
      version: version.toString(),
      page: Uri.https('github.com', '/$_repo/releases/tag/$tag'),
    );
  }
  throw const FormatException('缺少版本标签');
}

Future<AppRelease?> checkRelease(String installed) async {
  final client = HttpClient()..userAgent = 'Kite/$installed';
  try {
    final body = await _download(client).timeout(const Duration(seconds: 12));
    return parseRelease(body, installed);
  } on TimeoutException {
    throw const UpdateException('检查超时，请稍后再试');
  } on IOException {
    throw const UpdateException('无法连接 GitHub');
  } on FormatException {
    throw const UpdateException('无法识别发布版本');
  } finally {
    client.close(force: true);
  }
}

Future<String> _download(HttpClient client) async {
  final request = await client.getUrl(_latest);
  request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
  final response = await request.close();
  return switch (response.statusCode) {
    HttpStatus.ok => utf8.decodeStream(response),
    HttpStatus.notFound => throw const UpdateException('暂时无法获取版本信息'),
    HttpStatus.forbidden || HttpStatus.tooManyRequests =>
      throw const UpdateException('GitHub 暂时限制了请求，请稍后再试'),
    final code => throw UpdateException('检查更新失败（HTTP $code）'),
  };
}
