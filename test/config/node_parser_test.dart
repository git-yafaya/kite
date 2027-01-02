import 'package:flutter_test/flutter_test.dart';
import 'package:kite/config/config_error.dart';
import 'package:kite/config/node_parser.dart';
import 'package:kite/config/share_link.dart';

void main() {
  test('缺主机或多写 @ 的链接不把密码当成服务器或节点名', () {
    for (final link in [
      'hy2://fixture@',
      'hysteria2://fixture@:443',
      'hy2://fixture@?insecure=1#节点',
      'hy2://fixture@extra@node.example',
      'hy2://fixture@[extra@node.example]',
      'vless://fixture@@node.example?security=tls&type=ws',
      'vless://fixture@ ?security=tls&type=ws',
      'vless://fixture@%20?security=tls&type=ws',
    ]) {
      expect(
        () => parseShareLink(link),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            '报错不带凭据',
            isNot(contains('fixture')),
          ),
        ),
      );
    }
    final node = parseShareLink('hy2://p%40ss@[2001:db8::1]:443#A@东京');
    expect(node.name, 'A@东京');
    expect(node.outbound['server'], '2001:db8::1');
    expect(node.outbound['password'], 'p@ss');
  });

  test('链接和 JSON 的纯空白名称使用主机名，正常名称保持原样', () {
    expect(parseShareLink('hy2://a@x.example#%20%20').name, 'x.example');
    expect(parseShareLink('hy2://a@x.example#%20JP%20').name, ' JP ');
    final nodes = parseNodes(
      '[{"type":"http","server":"y.example","tag":"   "},'
      '{"type":"http","server":"z.example","tag":"東京 2"}]',
    );
    expect(nodes.map((n) => n.name), ['y.example', '東京 2']);
  });

  group('hysteria2 链接', () {
    test('解析官方文档示例, 含多端口和混淆', () {
      final node = parseShareLink(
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
      final node = parseShareLink('hy2://user:p%40ss@example.com');
      expect(node.name, 'example.com');
      expect(node.outbound['server_port'], 443);
      expect(node.outbound['password'], 'user:p@ss');
      expect(node.outbound.containsKey('obfs'), isFalse);
      expect(node.outbound['tls'], {'enabled': true});
    });

    test('mport 转成端口跳跃范围，空 mport 回退基础端口', () {
      final node = parseShareLink('hy2://a@example.com:443?mport=20000-30000');
      expect(node.outbound['server_ports'], ['20000:30000']);
      expect(node.outbound.containsKey('server_port'), isFalse);
      final emptyMport = parseShareLink('hy2://a@example.com:8443?mport=');
      expect(emptyMport.outbound['server_port'], 8443);
    });

    test('IPv6 主机去掉方括号', () {
      final node = parseShareLink('hy2://a@[2001:db8::1]:8443/#v6');
      expect(node.outbound['server'], '2001:db8::1');
      expect(node.outbound['server_port'], 8443);
      final local = parseShareLink('hy2://a@[fe80::1%wlan0]:443');
      expect(local.outbound['server'], 'fe80::1%wlan0');
    });

    test('支持 alpn、insecure=true 与 obfs=none', () {
      final node = parseShareLink(
        'hy2://a@example.com:443?alpn=h3,h2&insecure=true&obfs=none',
      );
      expect(node.outbound.containsKey('obfs'), isFalse);
      expect(node.outbound['tls'], {
        'enabled': true,
        'insecure': true,
        'alpn': ['h3', 'h2'],
      });
    });

    for (final link in [
      'trojan://a@example.com:443',
      'hy2://a@example.com?mport=1-2-3',
      'hy2://a@example.com:70000',
      'hy2://a@example.com:6000-5000',
      'hy2://a@example.com:1-2-3',
      'hy2://a@example.com:443,',
      'hy2://a@example.com?obfs=unknown',
      'hy2://a@example.com?obfs=gecko',
      'hy2://a@example.com?insecure=2',
      'hy2://a@example.com?alpn=h3,',
      'hy2://a@example.com?pinSHA256=deadbeef',
      'hy2://a@example.com?ech=AAAA',
      'hy2://%zz@example.com',
    ]) {
      test('拒绝 $link', () {
        expect(() => parseShareLink(link), throwsFormatException);
      });
    }
  });

  group('vless 链接', () {
    const base = 'vless://b831381d-6324-4d53-ad4f-8cda48b30811@example.com:443';

    test('解析 TLS + WebSocket', () {
      final node = parseShareLink(
        '$base?encryption=none&security=tls&type=ws&fp=chrome'
        '&host=cdn.example.com&sni=cdn.example.com&path=%2Fabc#%E4%B8%9C%E4%BA%AC',
      );
      expect(node.name, '东京');
      expect(node.outbound, {
        'type': 'vless',
        'server': 'example.com',
        'server_port': 443,
        'uuid': 'b831381d-6324-4d53-ad4f-8cda48b30811',
        'tls': {
          'enabled': true,
          'server_name': 'cdn.example.com',
          'utls': {'enabled': true, 'fingerprint': 'chrome'},
        },
        'transport': {
          'type': 'ws',
          'path': '/abc',
          'headers': {'Host': 'cdn.example.com'},
        },
      });
    });

    test('支持 ?ed=N 0-RTT 早期数据、扩展指纹与空可选参数', () {
      final early = parseShareLink(
        '$base?security=tls&type=ws&fp=chrome_pq&alpn=http%2F1.1'
        '&path=%2Fws%3Fed%3D2048#0rtt',
      );
      expect(early.name, '0rtt');
      expect(early.outbound['tls'], {
        'enabled': true,
        'alpn': ['http/1.1'],
        'utls': {'enabled': true, 'fingerprint': 'chrome_pq'},
      });
      expect(early.outbound['transport'], {
        'type': 'ws',
        'path': '/ws',
        'max_early_data': 2048,
        'early_data_header_name': 'Sec-WebSocket-Protocol',
      });

      final rootEarly = parseShareLink(
        '$base?security=tls&type=ws&sni=&host=&fp=&alpn=&path=%2F%3Fed%3D2560',
      );
      expect(rootEarly.outbound['tls'], {'enabled': true});
      expect(rootEarly.outbound['transport'], {
        'type': 'ws',
        'path': '/',
        'max_early_data': 2560,
        'early_data_header_name': 'Sec-WebSocket-Protocol',
      });

      final bareEarly = parseShareLink(
        '$base?security=tls&type=ws&path=%3Fed%3D1',
      );
      expect(bareEarly.outbound['transport'], {
        'type': 'ws',
        'path': '/',
        'max_early_data': 1,
        'early_data_header_name': 'Sec-WebSocket-Protocol',
      });
    });

    for (final link in [
      '$base?type=ws',
      '$base?security=tls',
      '$base?security=reality&type=ws',
      '$base?security=tls&type=grpc',
      '$base?security=tls&type=ws&flow=xtls-rprx-vision',
      '$base?security=tls&type=ws&encryption=mlkem768x25519plus',
      '$base?security=tls&type=ws&fp=netscape',
      '$base?security=tls&type=ws&alpn=h2',
      '$base?security=tls&type=ws&alpn=h2,http/1.1',
      '$base?security=tls&type=ws&path=%2Fws%3Fed%3D0',
      '$base?security=tls&type=ws&path=%2Fws%3Fed%3D65536',
      '$base?security=tls&type=ws&path=%2Fws%3Fed%3Dabc',
      '$base?security=tls&type=ws&path=%2Fws%3Ffoo%3D1',
      '$base?security=tls&type=ws&path=%2Fws%3Fed%3D2048%26foo%3D1',
      '$base?security=tls&type=ws&pbk=x',
      'vless://example.com:443?security=tls&type=ws',
      'vless://a@example.com:1-2?security=tls&type=ws',
    ]) {
      test('拒绝 $link', () {
        expect(() => parseShareLink(link), throwsFormatException);
      });
    }
  });

  group('粘贴内容', () {
    test('原始出站和编辑内容不把用户信息带入服务器或报错', () {
      for (final type in ['hysteria2', 'vless']) {
        final json =
            '{"type":"$type","tag":"fixture@","server":"fixture@",'
            '"server_port":443}';
        for (final parse in [parseNodes, parseOutbound]) {
          expect(
            () => parse(json),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                '地址错误',
                allOf(contains('服务器地址'), isNot(contains('fixture'))),
              ),
            ),
          );
        }
      }
    });

    test('原始出站必须提供服务器和端口，跳跃范围单独生效', () {
      for (final input in [
        '{"type":"vless","server_port":443}',
        '{"type":"vless","server":"","server_port":443}',
        '{"type":"vless","server":"   ","server_port":443}',
        '{"type":"hysteria2","server":"   ","server_port":443}',
        '{"type":"hysteria2","server":"a.example","tls":{"enabled":true}}',
        '{"type":"hysteria2","server":"a.example","server_ports":[]}',
        '{"type":"vless","server":"a.example"}',
        '{"type":"vless","server":"a.example","server_port":0}',
        '{"type":"vless","server":"a.example","server_port":65536}',
        '{"type":"vless","server":"a.example","server_port":"443"}',
      ]) {
        expect(() => parseNodes(input), throwsFormatException, reason: input);
        expect(
          () => parseOutbound(input),
          throwsFormatException,
          reason: input,
        );
      }
      for (final ranges in ['"4100:4200"', '["443:443","4100:4200"]']) {
        final raw =
            '{"type":"hysteria2","server":"x.example","server_ports":$ranges}';
        final outbound = parseOutbound(raw);
        expect(outbound.containsKey('server_port'), isFalse);
        expect(parseNodes(raw).single.outbound, outbound);
      }
    });

    test('多行链接', () {
      expect(parseNodes('hy2://a@x.com#1\n\n hy2://b@y.com#2 \n').length, 2);
    });

    test('单个出站保留全部字段', () {
      final node = parseNodes(
        '{"type":"hysteria2","tag":"hk","server":"x.com","server_port":443,"bbr_profile":"aggressive"}',
      ).single;
      expect(node.name, 'hk');
      expect(node.outbound, {
        'type': 'hysteria2',
        'server': 'x.com',
        'server_port': 443,
        'bbr_profile': 'aggressive',
      });
    });

    test('完整配置只取节点', () {
      final nodes = parseNodes(
        '{"outbounds":[{"type":"selector","tag":"s"},{"type":"direct"},'
        '{"type":"hysteria2","server":"x.com","server_port":443}]}',
      );
      expect(nodes.single.name, 'x.com');
    });

    test('JSON 写错时用中文指出行号, 导入和编辑一致', () {
      for (final parse in [parseNodes, parseOutbound]) {
        for (final (text, line) in [
          ('{\n  "type": "vless",\nx  "server": "a"\n}', 3),
          ('{\n  "type": "vless"', 2),
        ]) {
          expect(
            () => parse(text),
            throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'message',
                'JSON 格式有误，请检查第 $line 行',
              ),
            ),
          );
        }
      }
    });

    test('导入和 JSON 编辑共用端口、混淆校验，保留原始 TLS 字段', () {
      for (final fields in [
        '"server_port":0',
        '"server_port":"443"',
        '"server_port":65536',
        '"server_ports":["6000:5000"]',
        '"server_port":443,"obfs":{"type":"gecko","password":"o","min_packet_size":1300}',
      ]) {
        final raw = '{"type":"hysteria2","server":"node.example",$fields}';
        expect(() => parseNodes(raw), throwsFormatException);
        expect(() => parseOutbound(raw), throwsFormatException);
      }
      const raw =
          '{"type":"hysteria2","tag":"JP","server":"node.example",'
          '"server_port":443,"tls":{"enabled":false},"detour":"direct"}';
      final edited = parseOutbound(raw);
      expect(edited, parseNodes(raw).single.outbound);
      expect(edited['tls'], {'enabled': false});
      expect(edited['detour'], 'direct');
      expect(edited, isNot(contains('tag')));
      expect(() => parseOutbound('{"type":"selector"}'), throwsFormatException);
    });

    test('批量输入指出哪一条无法导入', () {
      expect(
        () => parseNodes(
          '[{"type":"hysteria2","server":"a.com","server_port":443},'
          '{"type":"hysteria2","tag":"HK","server":"b.com","server_port":0}]',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            '错误位置',
            contains('HK'),
          ),
        ),
      );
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

    test('内核错误里的出站下标越界时不崩溃', () {
      final nodes = parseNodes('hy2://a@x.com#HK\nhy2://b@y.com#JP');
      final text = describeConfigError(
        'initialize outbound[999]: TLS required',
        nodes,
        const [
          {'tag': 'proxy'},
        ],
      );
      expect(text, '请启用 TLS');
    });
  });
}
