import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/site_rule.dart';

void main() {
  test('网址只留域名, IP 原样保留', () {
    for (final (text, site) in [
      (' Example.com ', 'example.com'),
      ('https://www.example.com:8443/a?b=c', 'www.example.com'),
      ('example.com/path', 'example.com'),
      ('192.0.2.7', '192.0.2.7'),
      ('http://192.0.2.7:80/x', '192.0.2.7'),
      ('2001:db8::1', '2001:db8::1'),
      ('http://[2001:db8::1]/', '2001:db8::1'),
    ]) {
      expect(parseSite(text), site, reason: text);
    }
  });

  test('认不出来的和 IP 段报错', () {
    for (final text in [
      '',
      '  ',
      'localhost',
      'a b.com',
      '1.2.3',
      '10.0.0.0/8',
    ]) {
      expect(() => parseSite(text), throwsFormatException, reason: text);
    }
  });
}
