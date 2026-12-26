// 入口: 先读出本地数据再显示界面, 避免首屏闪动.
import 'package:material_ui/material_ui.dart';

import 'state/app_state.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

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
        home: HomePage(state: state),
      ),
    ),
  );
}
