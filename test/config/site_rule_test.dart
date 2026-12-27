import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/site_rule.dart';

void main() {
  test('IPv6 的等价写法指向同一地址，映射地址与对应 IPv4 命中同一规则', () {
    SiteRule rule(String value) =>
        SiteRule(site: parseSite(value), direct: false);
    final base = rule('2001:DB8::1');
    expect(base.sameSite(rule('https://[2001:db8:0:0:0:0:0:1]/')), isTrue);
    expect(base.sameSite(rule('2001:db8::2')), isFalse);
    final mapped = rule('::ffff:192.0.2.1');
    expect(mapped.sameSite(rule('::ffff:c000:201')), isTrue);
    expect(mapped.sameSite(rule('192.0.2.1')), isTrue);
    expect(rule('192.0.2.1').sameSite(mapped), isTrue);
    expect(rule('::192.0.2.1').sameSite(mapped), isFalse);
    expect(rule('::1').sameSite(rule('0.0.0.1')), isFalse);
    expect(mapped.sameSite(rule('example.com')), isFalse);
  });

  test('网址只留域名, IP 原样保留', () {
    for (final (text, site) in [
      (' Example.com ', 'example.com'),
      ('https://www.example.com:8443/a?b=c', 'www.example.com'),
      ('example.com/path', 'example.com'),
      ('abc.de/2026', 'abc.de'),
      ('example.com/path?next=https://cdn.example.org', 'example.com'),
      ('//example.com/path', 'example.com'),
      ('192.0.2.7', '192.0.2.7'),
      ('192.0.2.7:8080/12', '192.0.2.7'),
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
      '2001:db8::/32',
    ]) {
      expect(() => parseSite(text), throwsFormatException, reason: text);
    }
  });
}
