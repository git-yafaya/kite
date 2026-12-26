import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/node_parser.dart';

void main() {
  group('hysteria2 链接', () {
    test('解析官方文档示例, 含多端口和混淆', () {
      final node = parseHysteria2Link(
        'hysteria2://letmein@example.com:123,5000-6000/?insecure=1'
        '&obfs=gecko&obfs-password=gawr%26gura&sni=real.example.com#cool%20server',
      );
      expect(node.name, 'cool server');
      expect(node.outbound, {
        'type': 'hysteria2',
        'server': 'example.com',
        'server_ports': ['123:123', '5000:6000'],
        'password': 'letmein',
        'obfs': {'type': 'gecko', 'password': 'gawr&gura'},
        'tls': {
          'enabled': true,
          'server_name': 'real.example.com',
          'insecure': true,
        },
      });
    });

    test('缺省端口为 443, 缺省名称为主机', () {
      final node = parseHysteria2Link('hy2://user:p%40ss@example.com');
      expect(node.name, 'example.com');
      expect(node.outbound['server_port'], 443);
      expect(node.outbound['password'], 'user:p@ss');
      expect(node.outbound.containsKey('obfs'), isFalse);
      expect(node.outbound['tls'], {'enabled': true});
    });

    test('IPv6 主机去掉方括号', () {
      final node = parseHysteria2Link('hy2://a@[2001:db8::1]:8443/#v6');
      expect(node.outbound['server'], '2001:db8::1');
      expect(node.outbound['server_port'], 8443);
    });

    for (final link in [
      'vless://a@example.com:443',
      'hy2://a@example.com:70000',
      'hy2://a@example.com:6000-5000',
      'hy2://a@example.com:1-2-3',
      'hy2://a@example.com:443,',
      'hy2://a@example.com?obfs=unknown',
      'hy2://a@example.com?obfs=gecko',
      'hy2://a@example.com?pinSHA256=deadbeef',
      'hy2://a@example.com?ech=AAAA',
      'hy2://%zz@example.com',
    ]) {
      test('拒绝 $link', () {
        expect(() => parseHysteria2Link(link), throwsFormatException);
      });
    }
  });

  group('粘贴内容', () {
    test('多行链接', () {
      expect(parseNodes('hy2://a@x.com#1\n\n hy2://b@y.com#2 \n').length, 2);
    });

    test('单个出站保留全部字段', () {
      final node = parseNodes(
        '{"type":"hysteria2","tag":"hk","server":"x.com","bbr_profile":"aggressive"}',
      ).single;
      expect(node.name, 'hk');
      expect(node.outbound, {
        'type': 'hysteria2',
        'server': 'x.com',
        'bbr_profile': 'aggressive',
      });
    });

    test('完整配置只取节点', () {
      final nodes = parseNodes(
        '{"outbounds":[{"type":"selector","tag":"s"},{"type":"direct"},'
        '{"type":"hysteria2","server":"x.com"}]}',
      );
      expect(nodes.single.name, 'x.com');
    });

    for (final input in [
      '',
      '{',
      '[1]',
      '{"a":1}',
      '{"outbounds":1}',
      '[{"type":"direct"}]',
      '{"type":"hysteria2","server":"x.com","obfs":"gecko"}',
    ]) {
      test('拒绝 "$input"', () {
        expect(() => parseNodes(input), throwsFormatException);
      });
    }
  });
}
