import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/domestic_apps.dart';

void main() {
  test('认出国内应用, 不误伤海外版和浏览器', () {
    for (final app in [
      'com.tencent.mm',
      'com.tencent.wetype',
      'com.ss.android.ugc.aweme',
      'tv.danmaku.bili',
    ]) {
      expect(isDomesticApp(app), isTrue, reason: app);
    }
    for (final app in [
      'com.ss.android.ugc.trill',
      'com.tencent.mtt',
      'com.baidu.browser.apps',
      'com.lemon.lvoverseas',
      'com.android.chrome',
      'org.telegram.messenger',
    ]) {
      expect(isDomesticApp(app), isFalse, reason: app);
    }
  });
}
