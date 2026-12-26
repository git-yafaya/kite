// 界面测试共用: AppState 加载时会同步系统开关, 单个测试需要别的返回值时自己覆盖.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kite/system'),
      (_) async => null,
    ),
  );
  await testMain();
}
