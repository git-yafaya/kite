// 入口: 先读出本地数据再显示界面, 避免首屏闪动.
import 'package:material_ui/material_ui.dart';

import 'state/app_state.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.load();
  runApp(
    MaterialApp(
      title: 'Kite',
      theme: lightTheme,
      darkTheme: darkTheme,
      debugShowCheckedModeBanner: false,
      home: HomePage(state: state),
    ),
  );
}
