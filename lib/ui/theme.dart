// 主题: 每套配色只定底色, 墨色, 强调色, 其余颜色在 oklab 空间混合得到.
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const cardRadius = 24.0;
const controlRadius = 16.0;

/// 通栏主按钮的高度.
const wideButtonHeight = 52.0;
const _danger = Color(0xFFB5483A);

// 配色取自阴天的天空和褪色的天青瓷.
final lightTheme = _buildTheme(
  brightness: Brightness.light,
  paper: const Color(0xFFFAFBFB),
  ink: const Color(0xFF1E2A2F),
  accent: const Color(0xFF2A6B7C),
);

// 取自夜里的石板路和月光, 底色几乎不带颜色, 免得大块深色发绿.
final darkTheme = _buildTheme(
  brightness: Brightness.dark,
  paper: const Color(0xFF151618),
  ink: const Color(0xFFE9EAEC),
  accent: const Color(0xFF8FB3D1),
);

/// 系统开启 "减弱动态效果" 时返回零时长.
Duration motionDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 200);

/// 状态栏和底部系统导航栏都透明, 图标深浅跟主题走.
SystemUiOverlayStyle systemBars(Brightness brightness) {
  final icons = brightness == Brightness.light
      ? Brightness.dark
      : Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: brightness,
    statusBarIconBrightness: icons,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: icons,
    // 不让系统在按键导航下面垫一层半透明底.
    systemNavigationBarContrastEnforced: false,
  );
}

ThemeData _buildTheme({
  required Brightness brightness,
  required Color paper,
  required Color ink,
  required Color accent,
}) {
  final light = brightness == Brightness.light;
  // 卡片总比页面亮一层: 浅色把页面压暗, 深色把卡片提亮.
  final page = light ? mixOklab(paper, ink, 0.06) : paper;
  final card = light ? paper : mixOklab(paper, ink, 0.08);
  final raised = mixOklab(card, ink, 0.09);
  final border = mixOklab(card, ink, 0.16);
  final muted = mixOklab(paper, ink, 0.72);
  final danger = mixOklab(_danger, ink, light ? 0.1 : 0.55);

  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(controlRadius),
    borderSide: BorderSide(color: color),
  );
  const buttonShape = StadiumBorder();
  const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

  return ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: paper,
      // 选中项的淡主色底.
      primaryContainer: mixOklab(card, accent, light ? 0.16 : 0.2),
      onPrimaryContainer: ink,
      // 大块主色底: 深色主题里压暗, 免得整块发亮刺眼.
      primaryFixed: light ? accent : mixOklab(paper, accent, 0.45),
      onPrimaryFixed: light ? paper : ink,
      secondary: ink,
      onSecondary: paper,
      error: danger,
      onError: paper,
      surface: page,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainer: card,
      surfaceContainerHigh: raised,
      outline: border,
      shadow: light ? ink : Colors.black,
    ),
    scaffoldBackgroundColor: page,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: border,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: ink,
      selectionColor: mixOklab(card, accent, 0.35),
      selectionHandleColor: accent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: page,
      hintStyle: TextStyle(color: muted),
      labelStyle: TextStyle(color: muted),
      floatingLabelStyle: TextStyle(color: muted),
      border: inputBorder(border),
      enabledBorder: inputBorder(border),
      focusedBorder: inputBorder(mixOklab(card, ink, 0.4)),
      errorBorder: inputBorder(danger),
      focusedErrorBorder: inputBorder(danger),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: page,
      foregroundColor: ink,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemBars(brightness),
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
    ),
    dialogTheme: DialogThemeData(
      // 深色主题里再提亮一层, 才和压暗的背景分得开.
      backgroundColor: light ? card : mixOklab(card, ink, 0.06),
      barrierColor: light
          ? Colors.black38
          : Colors.black.withValues(alpha: 0.6),
      elevation: 0,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(color: muted, fontSize: 15, height: 22 / 15),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        textStyle: buttonText,
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 48),
        foregroundColor: ink,
        textStyle: buttonText,
        shape: buttonShape,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(paper),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? accent
            : mixOklab(card, ink, 0.45),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
    ),
    checkboxTheme: const CheckboxThemeData(
      shape: CircleBorder(),
      overlayColor: WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: paper, fontSize: 15),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(controlRadius),
      ),
    ),
  );
}

/// 等价于 CSS 的 color-mix(in oklab, a, b amount).
Color mixOklab(Color a, Color b, double amount) {
  final from = _toOklab(a);
  final to = _toOklab(b);
  return _fromOklab([
    for (var i = 0; i < 3; i++) from[i] + (to[i] - from[i]) * amount,
  ]);
}

/// 返回 oklab 的 [L, a, b].
List<double> _toOklab(Color color) {
  double linear(double c) =>
      c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4).toDouble();
  double cbrt(double x) => pow(x, 1 / 3).toDouble();

  final r = linear(color.r), g = linear(color.g), b = linear(color.b);
  final l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

Color _fromOklab(List<double> lab) {
  double gamma(double c) =>
      (c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055)
          .clamp(0.0, 1.0)
          .toDouble();
  double cube(double x) => x * x * x;

  final [lightness, a, b] = lab;
  final l = cube(lightness + 0.3963377774 * a + 0.2158037573 * b);
  final m = cube(lightness - 0.1055613458 * a - 0.0638541728 * b);
  final s = cube(lightness - 0.0894841775 * a - 1.2914855480 * b);
  return Color.from(
    alpha: 1,
    red: gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
    green: gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    blue: gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
  );
}
