import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/hysteria2.dart';

void main() {
  const outbound = {
    'type': 'hysteria2',
    'server': 'x.com',
    'server_ports': ['443:443', '5000:6000'],
    'password': 'p',
    'obfs': {
      'type': 'gecko',
      'password': 'o',
      'min_packet_size': 600,
      'max_packet_size': 1300,
    },
    'tls': {
      'enabled': true,
      'server_name': 'sni.com',
      'insecure': true,
      'alpn': ['h3'],
    },
    'bbr_profile': 'aggressive',
  };

  test('读出再写回不丢字段', () {
    final fields = Hysteria2Fields.fromOutbound(outbound);
    expect(fields.ports, '443,5000-6000');
    expect(fields.minPacketSize, '600');
    expect(fields.applyTo(outbound), outbound);
  });

  test('改成单端口并关闭混淆后, 旧字段被清掉', () {
    const fields = Hysteria2Fields(server: 'y.com', ports: '8443');
    final result = fields.applyTo(outbound);
    expect(result['server_port'], 8443);
    expect(result.containsKey('server_ports'), isFalse);
    expect(result.containsKey('obfs'), isFalse);
    expect(result['tls'], {
      'enabled': true,
      'alpn': ['h3'],
    });
  });

  test('gecko 包大小校验, 留空的一侧按内核默认值比较', () {
    Map<String, dynamic> apply(String min, String max) => Hysteria2Fields(
      server: 'x.com',
      obfs: Obfs.gecko,
      obfsPassword: 'o',
      minPacketSize: min,
      maxPacketSize: max,
    ).applyTo(const {});

    expect(apply('', '')['obfs'], {'type': 'gecko', 'password': 'o'});
    expect(() => apply('1300', ''), throwsFormatException);
    expect(() => apply('', '400'), throwsFormatException);
    expect(() => apply('0', ''), throwsFormatException);
    expect(() => apply('', '2049'), throwsFormatException);
    expect(() => apply('abc', ''), throwsFormatException);
  });

  test('缺少服务器地址时拒绝', () {
    expect(
      () => const Hysteria2Fields().applyTo(const {}),
      throwsFormatException,
    );
  });
}
