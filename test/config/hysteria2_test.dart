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

  test('未改端口时保留单端口跳跃和原有端口字段', () {
    for (final ranges in [
      '443:443',
      ['443:443'],
    ]) {
      final raw = {...outbound, 'server_ports': ranges, 'hop_interval': '5s'};
      final fields = Hysteria2Fields.fromOutbound(raw);
      expect(fields.ports, '443');
      expect(fields.applyTo(raw), raw);
      final both = {...raw, 'server_port': 8443};
      expect(fields.applyTo(both), both);
    }
  });

  test('没有端口时保存预填的 443，改动端口会重建跳跃范围', () {
    final missing = {...outbound}..remove('server_ports');
    final fields = Hysteria2Fields.fromOutbound(missing);
    expect(fields.applyTo(missing)['server_port'], 443);
    final old = {...outbound, 'server_ports': '443:443', 'server_port': 8443};
    const changed = Hysteria2Fields(server: 'x.com', ports: '4000-4100');
    final saved = changed.applyTo(old);
    expect(saved['server_ports'], ['4000:4100']);
    expect(saved.containsKey('server_port'), isFalse);
  });

  test('跳跃端口在拨号前拒绝无效间隔', () {
    for (final (min, max, field) in [
      ('1s', null, 'hop_interval'),
      ('-5s', null, 'hop_interval'),
      ('4s999ms', null, 'hop_interval'),
      ('4.999999999s', '10s', 'hop_interval'),
      (null, '15s', 'hop_interval_max'),
      ('0s', '10s', 'hop_interval_max'),
      ('1m30s', '89s', 'hop_interval_max'),
    ]) {
      expect(
        () => Hysteria2Fields.fromOutbound({
          ...outbound,
          'server_ports': '443:443',
          'hop_interval': ?min,
          'hop_interval_max': ?max,
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            '字段',
            contains(field),
          ),
        ),
        reason: '$min / $max',
      );
    }
  });

  test('保留内核支持的默认值、复合间隔和单位，固定端口不受间隔限制', () {
    for (final (min, max) in [
      ('0', null),
      ('0s', '0s'),
      ('5s', '0s'),
      ('5000ms', '5.0s'),
      ('1.001s3.999s', '5s'),
      ('4s999ms1000us', '1m30s'),
      ('1m30s', '1d'),
    ]) {
      final raw = {...outbound, 'hop_interval': min, 'hop_interval_max': ?max};
      expect(Hysteria2Fields.fromOutbound(raw).applyTo(raw), raw);
    }
    final single = {...outbound, 'server_port': 443, 'hop_interval': '1s'}
      ..remove('server_ports');
    expect(Hysteria2Fields.fromOutbound(single).applyTo(single), single);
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

  test('缺少服务器地址或 server_ports 缺少冒号、段数异常及错误 tls 类型时拒绝', () {
    expect(
      () => const Hysteria2Fields().applyTo(const {}),
      throwsFormatException,
    );
    expect(
      () => const Hysteria2Fields(server: 'x.com').applyTo({'tls': 'bad'}),
      throwsFormatException,
    );
    for (final bad in ['443-8443', '443:99999:443', '443:8443:9000', ':443']) {
      expect(
        () => Hysteria2Fields.fromOutbound({
          ...outbound,
          'server_ports': [bad],
        }),
        throwsFormatException,
        reason: bad,
      );
    }
  });
}
