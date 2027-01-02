// 主题: 「霁青晴风 × 曜石清辉」Oklab 视觉体系, 由底色、墨色、强调色推导全套层次与语义色阶.
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const cardRadius = 24.0;
const controlRadius = 16.0;

/// 通栏主按钮的高度.
const wideButtonHeight = 52.0;

/// 120Hz 顺滑减速曲线.
const motionCurve = Curves.easeOutQuint;

const _danger = Color(0xFFC93B2B);

/// 延迟分阶阈值 (毫秒): < 150 极速, 150..350 一般, > 350 或超时为慢/不可达.
const delayFastThreshold = 150;
const delayMediumThreshold = 350;

/// 语义扩展色板: 三阶延迟色、告警色与卡片微描边.
@immutable
class KiteColors extends ThemeExtension<KiteColors> {
  const KiteColors({
    required this.delayFast,
    required this.delayMedium,
    required this.delaySlow,
    required this.cardBorder,
  });

  /// 极速 (< 150 ms): 清翠碧色.
  final Color delayFast;

  /// 一般 (150 ~ 350 ms) 及日志警告: 温润琥珀.
  final Color delayMedium;

  /// 慢 (> 350 ms) 或超时/错误: 醒目朱砂红.
  final Color delaySlow;

  /// 悬浮卡片的细腻微边框 (浅色勾勒冷瓷轮廓, 深色提供微高光分界).
  final Color cardBorder;

  @override
  KiteColors copyWith({
    Color? delayFast,
    Color? delayMedium,
    Color? delaySlow,
    Color? cardBorder,
  }) => KiteColors(
    delayFast: delayFast ?? this.delayFast,
    delayMedium: delayMedium ?? this.delayMedium,
    delaySlow: delaySlow ?? this.delaySlow,
    cardBorder: cardBorder ?? this.cardBorder,
  );

  @override
  KiteColors lerp(ThemeExtension<KiteColors>? other, double t) {
    if (other is! KiteColors) return this;
    return KiteColors(
      delayFast: Color.lerp(delayFast, other.delayFast, t)!,
      delayMedium: Color.lerp(delayMedium, other.delayMedium, t)!,
      delaySlow: Color.lerp(delaySlow, other.delaySlow, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
    );
  }
}

extension KiteThemeContext on BuildContext {
  KiteColors get kiteColors => Theme.of(this).extension<KiteColors>()!;
}

/// 根据节点是否已测及毫秒数返回三阶语义色; 未测过返回 null.
Color? resolveDelayColor(
  BuildContext context, {
  required bool tested,
  required int? delay,
}) {
  if (!tested) return null;
  final palette = context.kiteColors;
  if (delay == null || delay > delayMediumThreshold) return palette.delaySlow;
  if (delay < delayFastThreshold) return palette.delayFast;
  return palette.delayMedium;
}

// 浅色主题「霁青晴风」: 冷瓷白悬浮卡片 + 冷雾底画布 + 松烟墨字 + 霁青主色.
final lightTheme = _buildTheme(
  brightness: Brightness.light,
  paper: const Color(0xFFFFFFFF),
  ink: const Color(0xFF101A21),
  accent: const Color(0xFF0B6E82),
  delayFast: const Color(0xFF107651),
  delayMedium: const Color(0xFF8F530A),
);

// 深色主题「曜石清辉」: 深曜石板分层底 + 霜白墨字 + 晴空青强调色.
final darkTheme = _buildTheme(
  brightness: Brightness.dark,
  paper: const Color(0xFF0E1217),
  ink: const Color(0xFFEAF0F5),
  accent: const Color(0xFF4AC2D8),
  delayFast: const Color(0xFF45C996),
  delayMedium: const Color(0xFFF0AE4E),
);

/// 系统开启 "减弱动态效果" 时返回零时长.
Duration motionDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 220);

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
  required Color delayFast,
  required Color delayMedium,
}) {
  final light = brightness == Brightness.light;
  // 卡片总比页面亮一层: 浅色融入一丝霁青冷雾压暗画布, 深色逐级提亮曜石卡片与抬升层.
  final page = light
      ? mixOklab(mixOklab(paper, accent, 0.045), ink, 0.036)
      : paper;
  final card = light ? paper : mixOklab(paper, ink, 0.08);
  final raised = mixOklab(card, ink, light ? 0.088 : 0.09);
  final border = mixOklab(card, ink, 0.16);
  final muted = mixOklab(paper, ink, light ? 0.70 : 0.72);
  final danger = mixOklab(_danger, ink, light ? 0.08 : 0.52);
  final cardHairline = ink.withValues(alpha: light ? 0.06 : 0.09);

  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(controlRadius),
    borderSide: BorderSide(color: color),
  );
  const buttonShape = StadiumBorder();
  const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

  return ThemeData(
    brightness: brightness,
    extensions: [
      KiteColors(
        delayFast: delayFast,
        delayMedium: delayMedium,
        delaySlow: danger,
        cardBorder: cardHairline,
      ),
    ],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: paper,
      // 选中项的通透主色底.
      primaryContainer: mixOklab(card, accent, light ? 0.13 : 0.18),
      onPrimaryContainer: ink,
      // 已连接主卡底色: 浅色清亮霁青, 深色沉稳深青不刺眼.
      primaryFixed: light ? accent : mixOklab(paper, accent, 0.44),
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
      cursorColor: accent,
      selectionColor: mixOklab(card, accent, 0.32),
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
      focusedBorder: inputBorder(mixOklab(card, accent, 0.48)),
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
          : Colors.black.withValues(alpha: 0.64),
      elevation: 0,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: cardHairline),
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
            : mixOklab(card, ink, 0.42),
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
