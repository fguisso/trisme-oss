import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/tool_presentation.dart';

import '../support/fixture_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  for (final legacy in [false, true]) {
    test(
      'Active turn survives socket loss with no assistant snapshot ($legacy)',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final fixture = FixtureServer(legacy: legacy)..holdResponse = true;
        await fixture.start();
        final store = ChatStore(
          await SharedPreferences.getInstance(),
          allowLocalHttp: true,
        );
        try {
          await store.configure(
            ConnectionSettings(url: fixture.url, username: 'fixture'),
            'fixture-only',
          );
          await store.newConversation();
          final c = store.active!;
          store.setDraft('Mostre o andamento');
          await store.send();
          final work = c.messages.last;
          expect(work.streaming, true);
          expect(work.workStartedAt, isNotNull);
          expect(work.activities, isEmpty);
          final ws = fixture.sockets.single;
          fixture.event(ws, 'reasoning.delta', c.wireId, {
            'text': 'Conferindo dados',
          });
          await _until(() => work.activities.isNotEmpty);
          final started = work.workStartedAt;
          fixture.resumeOverrides[c.historyId] = {
            'running': true,
            'inflight': {'user': 'Mostre o andamento', 'assistant': ''},
            'last_sequence': fixture.sequences[c.wireId],
          };
          await ws.close();
          await _until(() => !store.connected);
          expect(c.messages.last, same(work));
          expect(c.running, true);
          await store.connect();
          expect(c.attached, true);
          expect(c.messages.map((m) => m.role), ['user', 'assistant']);
          expect(c.messages.last, same(work));
          expect(c.messages.last.workStartedAt, started);
          expect(
            c.messages.last.activities.single['output'],
            'Conferindo dados',
          );
          expect(fixture.submissions, 1);
          fixture.event(fixture.sockets.single, 'message.complete', c.wireId, {
            'text': 'Concluído',
          });
          await _until(() => c.messages.last.text == 'Concluído');
          expect(c.running, false);
          expect(c.messages.last.streaming, false);
        } finally {
          store.dispose();
          await fixture.close();
        }
      },
    );
  }
  test(
    '#5 #13 terminal turns stop animation without inventing tool completion',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final fixture = FixtureServer();
      await fixture.start();
      final store = ChatStore(
        await SharedPreferences.getInstance(),
        allowLocalHttp: true,
      );
      try {
        await store.configure(
          ConnectionSettings(url: fixture.url, username: 'fixture'),
          'fixture-only',
        );
        await store.newConversation();
        final c = store.active!;
        final ws = fixture.sockets.single;
        for (final (outcome, status) in [
          ('cancelled', 'Interrompido'),
          ('failed', 'Falhou'),
          ('success', 'Resultado não confirmado'),
        ]) {
          fixture.event(ws, 'message.start', c.wireId, {});
          fixture.event(ws, 'tool.start', c.wireId, {
            'tool_id': 'tool-$outcome',
            'name': 'terminal',
            'args': {'command': 'printf synthetic'},
          });
          fixture.event(ws, 'message.complete', c.wireId, {'outcome': outcome});
          final end = DateTime.now().add(const Duration(seconds: 3));
          while (c.messages.lastOrNull?.activities.lastOrNull?['tool_id'] !=
                  'tool-$outcome' ||
              c.messages.last.streaming) {
            if (DateTime.now().isAfter(end)) {
              fail('Terminal turn not delivered');
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(c.running, false);
          expect(c.messages.last.streaming, false);
          expect(
            ToolPresentation(c.messages.last.activities.last).status,
            status,
          );
        }
      } finally {
        store.dispose();
        await fixture.close();
      }
    },
  );
}

Future<void> _until(bool Function() check) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!check()) {
    if (DateTime.now().isAfter(deadline)) fail('Esperando evento da fixture');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
