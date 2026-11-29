import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/models.dart';

import '../support/fixture_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test('Disposing during gateway readiness promptly rejects the pending connection', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true)..emitReady = false;
    await server.start();
    final gateway = HermesGateway(
      ConnectionSettings(url: server.url, username: 'fixture'),
      allowLocalHttp: true,
    );
    try {
      await gateway.login('fixture-only');
      final connection = gateway.connect();
      final rejected = expectLater(connection, throwsA(isA<GatewayFailure>()));
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (server.sockets.isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Socket was not established');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      server.sockets.single.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'fixture.unsupported',
          'id': 'before-ready-probe',
          'params': {},
        }),
      );
      while (!server.responses.containsKey('before-ready-probe')) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Socket input was not attached');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await gateway.dispose();
      await rejected.timeout(const Duration(seconds: 1));
    } finally {
      await gateway.dispose();
      await server.close();
    }
  });
  test('Disposing a socket stops queued incoming events before closing its event stream', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true);
    await server.start();
    final gateway = HermesGateway(
      ConnectionSettings(url: server.url, username: 'fixture'),
      allowLocalHttp: true,
    );
    var lateEvents = 0;
    final sub = gateway.events.listen((event) {
      if (gateway.closed) lateEvents++;
    });
    try {
      await gateway.login('fixture-only');
      await gateway.connect();
      final ws = server.sockets.single;
      final closing = gateway.dispose();
      for (var i = 0; i < 30; i++) {
        server.event(ws, 'message.delta', 'own-fixture', {'text': 'queued $i'});
      }
      await closing;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(lateEvents, 0);
      await gateway.dispose(); // Closing an already disposed client is safe.
    } finally {
      await sub.cancel();
      await server.close();
    }
  });
}
