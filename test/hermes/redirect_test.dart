import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/models.dart';

import '../support/fixture_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('WebSocket authentication never follows a dashboard redirect', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final fixture = FixtureServer();
    await fixture.start();
    final otherOrigin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    otherOrigin.listen((req) {
      requests++;
      req.response.close();
    });
    fixture.redirectWsTo = 'http://127.0.0.1:${otherOrigin.port}/capture';
    final gateway = HermesGateway(
      ConnectionSettings(url: fixture.url, username: 'fixture'),
      allowLocalHttp: true,
    );
    try {
      await gateway.login('fixture-only');
      await expectLater(gateway.connect(), throwsA(isA<GatewayFailure>()));
      expect(requests, 0);
    } finally {
      await gateway.dispose();
      await fixture.close();
      await otherOrigin.close(force: true);
    }
  });
}
