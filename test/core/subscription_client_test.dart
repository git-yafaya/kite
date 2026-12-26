import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kite/core/subscription_client.dart';

void main() {
  test('跟随正常跳转，错误跳转地址不会泄漏订阅凭据或抛出底层异常', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/list') {
        request.response.write('body');
      } else {
        final port = path.substring(1);
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:$port/list?token=private-fixture',
          );
      }
      await request.response.close();
    });
    final address = Uri.parse('http://127.0.0.1:${server.port}/');
    expect(await fetchSubscription(address.resolve('${server.port}')), 'body');
    for (final invalid in ['65536', 'oops']) {
      await expectLater(
        fetchSubscription(address.resolve(invalid)),
        throwsA(
          isA<SubscriptionException>().having(
            (e) => e.message,
            '跳转地址',
            isNot(contains('private-fixture')),
          ),
        ),
      );
    }
  });
}
