import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('#9 authenticated REST never follows another origin or a scheme-changing redirect', () async {
    var leakedRequests = 0;
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    other.listen((r) {
      leakedRequests++;
      r.response.close();
    });
    final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var target = 'http://127.0.0.1:${other.port}/capture';
    source.listen((r) {
      r.response.statusCode = 302;
      r.response.headers.set('location', target);
      r.response.close();
    });
    final origin = 'http://127.0.0.1:${source.port}';
    final gateway = HermesGateway(
      ConnectionSettings(url: origin, httpConsentOrigin: origin),
    );
    try {
      await gateway.importSessionCookies([
        'hermes_session_at=synthetic-cookie; Path=/; HttpOnly',
        'secure_only=synthetic-secure; Path=/; Secure; HttpOnly',
      ]);
      expect(
        gateway.cookieHeader,
        contains('hermes_session_at=synthetic-cookie'),
      );
      expect(gateway.cookieHeader, isNot(contains('secure_only')));
      for (final next in [
        'http://127.0.0.1:${other.port}/capture',
        'https://127.0.0.1:${other.port}/capture',
      ]) {
        target = next;
        await expectLater(
          gateway.request('GET', '/api/config'),
          throwsA(
            isA<GatewayFailure>().having((e) => e.code, 'redirect status', 302),
          ),
        );
      }
      expect(leakedRequests, 0);
    } finally {
      await gateway.dispose();
      await source.close(force: true);
      await other.close(force: true);
    }
  });
  test('#9 HTTPS rejects an untrusted certificate and keeps TLS validation enabled', () async {
    final directory = await Directory.systemTemp.createTemp('trisme-tls-test');
    final cert = '${directory.path}/cert.pem';
    final key = '${directory.path}/key.pem';
    final generated = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
      '-keyout',
      key,
      '-out',
      cert,
    ]);
    expect(
      generated.exitCode,
      0,
      reason: 'Could not generate synthetic local TLS fixture',
    );
    final context = SecurityContext()
      ..useCertificateChain(cert)
      ..usePrivateKey(key);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    var authenticated = 0;
    server.listen((r) {
      authenticated++;
      r.response.write('{}');
      r.response.close();
    }, onError: (_) {});
    final gateway = HermesGateway(
      ConnectionSettings(url: 'https://127.0.0.1:${server.port}'),
    );
    try {
      await expectLater(
        gateway.request('GET', '/api/status'),
        throwsA(
          isA<GatewayFailure>().having(
            (e) => e.message,
            'TLS error',
            contains('certificado HTTPS'),
          ),
        ),
      );
      expect(authenticated, 0);
      expect(gateway.base.scheme, 'https');
    } finally {
      await gateway.dispose();
      await server.close(force: true);
      await directory.delete(recursive: true);
    }
  });
}
