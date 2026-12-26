// 入口: 先读出本地数据再显示界面, 避免首屏闪动.
import 'package:material_ui/material_ui.dart';

import 'state/app_state.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

const _locale = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hans',
  countryCode: 'CN',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.load();
  runApp(
    ValueListenableBuilder(
      valueListenable: state.appearance,
      builder: (_, appearance, _) => MaterialApp(
        title: 'Kite',
        theme: lightTheme,
        darkTheme: darkTheme,
        themeMode: switch (appearance) {
          Appearance.system => ThemeMode.system,
          Appearance.light => ThemeMode.light,
          Appearance.dark => ThemeMode.dark,
        },
        debugShowCheckedModeBanner: false,
        // 界面只有中文, 系统自带的文字 (粘贴菜单, 返回按钮) 和字形也固定用简体中文.
        locale: _locale,
        supportedLocales: const [_locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: HomePage(state: state),
      ),
    ),
  );
}
