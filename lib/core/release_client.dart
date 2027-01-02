// 检查、下载 GitHub 正式版，不访问节点或订阅数据。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';

const _repo = 'git-yafaya/kite';
final _latest = Uri.https('api.github.com', '/repos/$_repo/releases/latest');

const _sha256 = 'sha256:';
const _checkConnectTimeout = Duration(seconds: 8);
const _checkTimeout = Duration(seconds: 12);
const _apkConnectTimeout = Duration(seconds: 10);
const _idleTimeout = Duration(seconds: 30);

/// [size] 和 [digest] 是安装包的字节数和 SHA-256, [notice] 是更新公告 (Markdown).
typedef AppRelease = ({
  String version,
  Uri apk,
  int size,
  String digest,
  String notice,
});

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
      if (asset
          case {
            'name': final String found,
            'size': final int size,
            'digest': final String digest,
          }
          when found == name && size > 0 && digest.startsWith(_sha256)) {
        return (
          version: version.toString(),
          apk: Uri.https('github.com', '/$_repo/releases/download/$tag/$name'),
          size: size,
          digest: digest.substring(_sha256.length).toLowerCase(),
          notice: notice,
        );
      }
    }
  }
  throw const FormatException('缺少版本标签、公告或安装包');
}

/// [body] 是 GitHub 的原始响应, 可以保存下来以后再交给 [parseRelease].
Future<({String body, AppRelease? release})> checkRelease(
  String installed,
) async {
  final client = HttpClient()..userAgent = 'Kite/$installed';
  try {
    final body = await _fetchLatest(client).timeout(_checkTimeout);
    return (body: body, release: parseRelease(body, installed));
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

/// 下载安装包并返回它的位置. 上次没下完时接着下载, 已经下载完整时直接返回.
/// 这里只核对内容完整, 是否可信由系统安装时核对签名.
Future<File> downloadRelease(
  AppRelease release,
  void Function(int percent) onProgress, {
  Duration connectTimeout = _apkConnectTimeout,
  Duration idleTimeout = _idleTimeout,
}) async {
  // 安卓上是 code_cache 目录，升级后系统会清空，不用自己删旧包。
  final file = File('${Directory.systemTemp.path}/kite-${release.version}.apk');
  var saved = file.existsSync() ? file.lengthSync() : 0;
  if (saved > release.size) {
    file.deleteSync();
    saved = 0;
  }
  if (saved != release.size) {
    await _fetchApk(
      release,
      file,
      saved,
      onProgress,
      connectTimeout: connectTimeout,
      idleTimeout: idleTimeout,
    );
  }
  final digest = await sha256.bind(file.openRead()).first;
  if ('$digest' != release.digest.toLowerCase()) {
    file.deleteSync();
    throw const UpdateException('安装包有误，请重试');
  }
  return file;
}

Future<void> _fetchApk(
  AppRelease release,
  File file,
  int offset,
  void Function(int percent) onProgress, {
  required Duration connectTimeout,
  required Duration idleTimeout,
}) async {
  final client = HttpClient()..userAgent = 'Kite';
  try {
    final request = await client.getUrl(release.apk).timeout(connectTimeout);
    if (offset > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
    }
    final response = await request.close().timeout(idleTimeout);
    if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
      if (file.existsSync()) file.deleteSync();
      throw const UpdateException('安装包续传失效，请重试');
    }
    // 服务器不支持续传时返回 200 和完整内容，要从头写。
    final resumed = response.statusCode == HttpStatus.partialContent;
    if (!resumed && response.statusCode != HttpStatus.ok) {
      throw UpdateException('下载失败（HTTP ${response.statusCode}）');
    }
    final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
    if (resumed &&
        contentRange != null &&
        !contentRange.startsWith('bytes $offset-')) {
      if (file.existsSync()) file.deleteSync();
      throw const UpdateException('安装包续传范围有误，请重试');
    }
    var received = resumed ? offset : 0;
    var lastPercent = -1;
    // Stream.pipe 在上游报错时不会关闭 sink，显式收尾保证断流后刷盘且不漏文件句柄。
    final sink = file.openWrite(
      mode: resumed ? FileMode.append : FileMode.write,
    );
    try {
      await sink.addStream(
        response.timeout(idleTimeout).map((chunk) {
          received += chunk.length;
          final percent = (received * 100 ~/ release.size).clamp(0, 100);
          if (percent != lastPercent) {
            lastPercent = percent;
            onProgress(percent);
          }
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
  } on TimeoutException {
    throw const UpdateException('下载中断，请重试');
  } on IOException {
    throw const UpdateException('下载中断，请重试');
  } finally {
    client.close(force: true);
  }
}

Future<String> _fetchLatest(HttpClient client) async {
  final request = await client.getUrl(_latest).timeout(_checkConnectTimeout);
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
