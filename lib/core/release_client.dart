// 仅在用户点按时检查、下载 GitHub 正式版，不访问节点或订阅数据。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';

const _repo = 'git-yafaya/kite';
final _latest = Uri.https('api.github.com', '/repos/$_repo/releases/latest');

const _idleTimeout = Duration(seconds: 30);

/// [size] 是安装包的字节数, [notice] 是这一版的更新公告 (Markdown).
typedef AppRelease = ({String version, Uri apk, int size, String notice});

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
}

AppRelease? parseRelease(String body, String installed) {
  final data = jsonDecode(body);
  if (data case {
    'tag_name': final String tag,
    'body': final String notice,
    'assets': final List<dynamic> assets,
  }) {
    final version = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
    if (version <= Version.parse(installed)) return null;
    final name = 'kite-$tag.apk';
    for (final asset in assets) {
      if (asset case {'name': final String found, 'size': final int size}
          when found == name && size > 0) {
        return (
          version: version.toString(),
          apk: Uri.https('github.com', '/$_repo/releases/download/$tag/$name'),
          size: size,
          notice: notice,
        );
      }
    }
  }
  throw const FormatException('缺少版本标签、公告或安装包');
}

Future<AppRelease?> checkRelease(String installed) async {
  final client = HttpClient()..userAgent = 'Kite/$installed';
  try {
    final body = await _fetchLatest(client)
        .timeout(const Duration(seconds: 12));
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

/// 下载安装包并返回它的位置, 已经下载完整时直接返回.
/// 安装包是否可信由系统安装时核对签名.
Future<File> downloadRelease(
  AppRelease release,
  void Function(int percent) onProgress,
) async {
  // 安卓上是 code_cache 目录，升级后系统会清空，不用自己删旧包。
  final file = File('${Directory.systemTemp.path}/kite-${release.version}.apk');
  if (file.existsSync() && file.lengthSync() == release.size) return file;
  final client = HttpClient()..userAgent = 'Kite';
  try {
    final request = await client.getUrl(release.apk).timeout(_idleTimeout);
    final response = await request.close().timeout(_idleTimeout);
    if (response.statusCode != HttpStatus.ok) {
      throw UpdateException('下载失败（HTTP ${response.statusCode}）');
    }
    var received = 0;
    await response
        .timeout(_idleTimeout)
        .map((chunk) {
          received += chunk.length;
          onProgress(received * 100 ~/ release.size);
          return chunk;
        })
        .pipe(file.openWrite());
    return file;
  } on TimeoutException {
    throw const UpdateException('下载超时，请重试');
  } on IOException {
    throw const UpdateException('下载失败，请重试');
  } finally {
    client.close(force: true);
  }
}

Future<String> _fetchLatest(HttpClient client) async {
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
