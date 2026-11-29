import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';

import '../support/fixture_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  Future<void> until(bool Function() ready) async {
    final end = DateTime.now().add(const Duration(seconds: 5));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) {
        fail('Control frame not delivered');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  for (final legacy in [true, false]) {
    test(
      'Exact control identity, cancellation and read-only authority (legacy=$legacy)',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final fixture = FixtureServer(legacy: legacy);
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
          if (legacy) {
            ws.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'method': 'clarify',
                'id': 'clarify-exact-1',
                'params': {
                  'session_id': c.wireId,
                  'questions': [
                    {
                      'qid': 'q1',
                      'question': 'Qual opção?',
                      'choices': ['A', 'B'],
                      'multi_select': false,
                    },
                  ],
                },
              }),
            );
            await until(() => store.approvals.isNotEmpty);
            expect(store.approvals.single.kind, 'clarify');
            await store.answerClarify(store.approvals.single, {'q1': 'B'});
            await until(() => fixture.responses.containsKey('clarify-exact-1'));
            expect(fixture.responses['clarify-exact-1']['answers'], {
              'q1': 'B',
            });
            ws.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'method': 'approval',
                'id': 'approval-exact-1',
                'params': {
                  'session_id': c.wireId,
                  'description': 'Test-only action',
                },
              }),
            );
          } else {
            fixture.event(ws, 'approval.request', c.wireId, {
              'prompt_id': 'approval-exact-1',
              'description': 'Test-only action',
            });
          }
          await until(() => store.approvals.isNotEmpty);
          await store.answer(store.approvals.single, false);
          if (legacy) {
            await until(
              () => fixture.responses.containsKey('approval-exact-1'),
            );
            expect(fixture.responses['approval-exact-1']['choice'], 'deny');
          } else {
            expect(fixture.lastApproval?['prompt_id'], 'approval-exact-1');
            expect(fixture.lastApproval?['execution_generation'], 1);
          }
          if (legacy) {
            ws.add(jsonEncode({'jsonrpc': '2.0', 'method': 'approval', 'id': 'session-choice',
              'params': {'session_id': c.wireId, 'choices': ['once', 'session', 'deny']}}));
          } else {
            fixture.event(ws, 'approval.request', c.wireId, {'prompt_id': 'session-choice', 'choices': ['once', 'session', 'deny']});
          }
          await until(() => store.approvals.isNotEmpty);
          await store.answerChoice(store.approvals.single, 'session');
          if (legacy) {
            await until(() => fixture.responses.containsKey('session-choice'));
            expect(fixture.responses['session-choice']['choice'], 'session');
          } else {
            expect(fixture.lastApproval?['choice'], 'session');
            expect(fixture.lastApproval?['prompt_id'], 'session-choice');
          }
          fixture.event(ws, 'approval.request', c.wireId, {
            'prompt_id': 'cancel-this',
          });
          await until(() => store.approvals.isNotEmpty);
          fixture.event(ws, 'request.cancel', c.wireId, {'id': 'cancel-this'});
          await until(() => store.approvals.isEmpty);
          final stale = Approval('old-generation', c.id, {
            'execution_generation': 0,
          }, canonical: true);
          store.approvals.add(stale);
          final before = fixture.methods.length;
          await store.answer(stale, true);
          expect(fixture.methods.length, before);
          expect(store.approvals, isEmpty);
          fixture.event(ws, 'approval.request', 'telegram-external', {
            'prompt_id': 'external-request',
          });
          await Future<void>.delayed(const Duration(milliseconds: 30));
          expect(store.approvals, isEmpty);
        } finally {
          await store.disconnect();
          store.dispose();
          await fixture.close();
        }
      },
    );
  }
  test(
    'A rejected resume never leaves cached own-session controls enabled',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final fixture = FixtureServer(legacy: true);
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
        expect(store.canWrite, isTrue);
        fixture.rejectResume = true;
        await store.open(c);
        expect(store.connected, isTrue);
        expect(store.canWrite, isFalse);
        final before = fixture.submissions;
        store.setDraft('Protected after rejected resume');
        await store.send();
        expect(fixture.submissions, before);
        fixture.rejectResume = false;
        await until(() => store.canWrite);
        expect(c.draft, 'Protected after rejected resume');
      } finally {
        await store.disconnect();
        store.dispose();
        await fixture.close();
      }
    },
  );
}
