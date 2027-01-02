import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  for (final (name, theme) in [('浅色', lightTheme), ('深色', darkTheme)]) {
    test('$name主题文字与三阶延迟语义色对比度达到 4.5, 各层底色能分开', () {
      final c = theme.colorScheme;
      final ext = theme.extension<KiteColors>()!;
      for (final layer in [
        c.surface,
        c.surfaceContainer,
        c.surfaceContainerHigh,
        c.primaryContainer,
      ]) {
        for (final text in [
          c.onSurface,
          c.onSurfaceVariant,
          c.error,
          ext.delayFast,
          ext.delayMedium,
          ext.delaySlow,
        ]) {
          expect(_contrast(text, layer), greaterThanOrEqualTo(4.5));
        }
      }
      for (final layer in [c.surfaceContainer, c.primaryContainer]) {
        expect(_contrast(c.primary, layer), greaterThanOrEqualTo(4.5));
      }
      expect(_contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
      expect(
        _contrast(c.onPrimaryFixed, c.primaryFixed),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrast(c.surface, c.surfaceContainer), greaterThan(1.1));
      expect(
        _contrast(c.surfaceContainer, c.surfaceContainerHigh),
        greaterThan(1.15),
      );
    });
  }

  testWidgets('三阶语义延迟配色: 极速碧色、一般琥珀、慢速与超时朱砂红', (tester) async {
    for (final theme in [lightTheme, darkTheme]) {
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: theme,
          home: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox();
            },
          ),
        ),
      );
      final ext = theme.extension<KiteColors>()!;
      expect(resolveDelayColor(captured, tested: false, delay: null), isNull);
      expect(
        resolveDelayColor(captured, tested: true, delay: 20),
        ext.delayFast,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: 149),
        ext.delayFast,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: 150),
        ext.delayMedium,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: 350),
        ext.delayMedium,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: 351),
        ext.delaySlow,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: 2000),
        ext.delaySlow,
      );
      expect(
        resolveDelayColor(captured, tested: true, delay: null),
        ext.delaySlow,
      );
    }
  });

  test('启动画面的底色和页面一致', () {
    for (final (dir, theme) in [
      ('values', lightTheme),
      ('values-night', darkTheme),
    ]) {
      final page = theme.scaffoldBackgroundColor.toARGB32();
      final hex = page.toRadixString(16).substring(2).toUpperCase();
      expect(
        File('android/app/src/main/res/$dir/colors.xml').readAsStringSync(),
        contains('<color name="page">#$hex</color>'),
      );
    }
  });

  test('启动与运行窗口都显式使用透明导航栏，三键深浅由当前界面控制', () {
    for (final (dir, theme, icons) in [
      ('values', lightTheme, Brightness.dark),
      ('values-night', darkTheme, Brightness.light),
    ]) {
      final xml = File('android/app/src/main/res/$dir/styles.xml')
          .readAsStringSync();
      const item =
          '<item name="android:navigationBarColor">@android:color/transparent</item>';
      expect(item.allMatches(xml), hasLength(2));
      expect(
        systemBars(theme.brightness).systemNavigationBarIconBrightness,
        icons,
      );
      expect(
        theme.appBarTheme.systemOverlayStyle?.systemNavigationBarIconBrightness,
        icons,
      );
    }
  });
}
