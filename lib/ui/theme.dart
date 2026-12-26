// 主题: 每套配色只定底色, 墨色, 强调色, 其余颜色在 oklab 空间混合得到.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

const _danger = Color(0xFFB5483A);

final lightTheme = _buildTheme(
  brightness: Brightness.light,
  paper: const Color(0xFFF7F5EF),
  ink: const Color(0xFF2A2B27),
  accent: const Color(0xFF2D765B),
);

final darkTheme = _buildTheme(
  brightness: Brightness.dark,
  paper: const Color(0xFF1A1C1A),
  ink: const Color(0xFFE8E6DE),
  accent: const Color(0xFF5EBA98),
);

/// 系统开启 "减弱动态效果" 时返回零时长.
Duration motionDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 200);

ThemeData _buildTheme({
  required Brightness brightness,
  required Color paper,
  required Color ink,
  required Color accent,
}) {
  final card = mixOklab(paper, ink, 0.05);
  final raised = mixOklab(card, ink, 0.07);
  final border = mixOklab(paper, ink, 0.16);
  final muted = mixOklab(paper, ink, 0.62);
  final focusedBorder = mixOklab(paper, ink, 0.4);
  final onAccent = paper;

  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color),
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );

  return ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: onAccent,
      secondary: accent,
      onSecondary: onAccent,
      error: _danger,
      onError: paper,
      surface: paper,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainer: card,
      surfaceContainerHigh: raised,
      outline: border,
    ),
    scaffoldBackgroundColor: paper,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: border,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: ink,
      selectionColor: mixOklab(paper, accent, 0.3),
      selectionHandleColor: accent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: inputBorder(border),
      enabledBorder: inputBorder(border),
      focusedBorder: inputBorder(focusedBorder),
      errorBorder: inputBorder(_danger),
      focusedErrorBorder: inputBorder(_danger),
      floatingLabelStyle: TextStyle(color: muted),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: ink,
      scrolledUnderElevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 48),
        foregroundColor: ink,
        shape: buttonShape,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: paper),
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
