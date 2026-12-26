// 系统文件选择器只负责传输用户选中的文档，备份格式由 config 层处理。
import 'dart:convert';

import 'package:flutter/services.dart';

class BackupChannel {
  static const _channel = MethodChannel('kite/backup');

  Future<bool> save(String contents) async {
    final day = DateTime.now().toIso8601String().split('T').first;
    return (await _channel.invokeMethod<bool>('save', {
      'name': 'kite-backup-$day.json',
      'bytes': utf8.encode(contents),
    }))!;
  }

  Future<String?> pick() async {
    final bytes = await _channel.invokeMethod<Uint8List>('pick');
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('请选择 UTF-8 编码的 Kite 备份文件');
    }
  }
}
