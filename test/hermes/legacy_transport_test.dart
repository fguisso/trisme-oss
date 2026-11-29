import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/visualize_prompt.dart';

import '../support/fixture_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global =
      null; // Real loopback sockets to the isolated fixture only.
  Future<void> until(bool Function() ready) async {
    final end = DateTime.now().add(const Duration(seconds: 12));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) {
        fail('Timed out waiting for gateway state');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  for (final legacy in [true, false]) {
    test(
      'Visualize rules travel with a short prompt (legacy=$legacy)',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final server = FixtureServer(legacy: legacy)..holdResponse = true;
        await server.start();
        final store = ChatStore(
          await SharedPreferences.getInstance(),
          allowLocalHttp: true,
        );
        try {
          await store.configure(
            ConnectionSettings(url: server.url, username: 'fixture'),
            'fixture-only',
          );
          await store.newConversation();
          final c = store.active!;
          const request = '/visualize um diagrama de exemplo';
          store.setDraft(request);
          await store.send();
          final sent =
              server.histories[c.historyId]!.single['content'] as String;
          expect(sent, contains('trisme-form'));
          expect(displayVisualizePrompt(sent), request);
          expect(c.title, request);
          expect(c.draft, isEmpty);

          const queued = 'Por favor /visualize a receita por mês';
          store.setDraft(queued);
          store.enqueue();
          expect(c.queuedMessages, [queued]);
          server.steerResult = {'status': 'rejected', 'delivered': false};
          await store.steerQueuedMessage(c, 0, queued);
          expect(server.steers.single['text'], prepareVisualizePrompt(queued));
          expect(c.queuedMessages, [queued]);
          server.event(server.sockets.single, 'message.complete', c.wireId, {
            'text': 'Pronto',
          });
          await until(
            () => server.submissions == 2 && c.unresolvedInput == null,
          );
          expect(
            server.histories[c.historyId]!.last['content'],
            prepareVisualizePrompt(queued),
          );
          expect(c.queuedMessages, isEmpty);
        } finally {
          await store.disconnect();
          store.dispose();
          await server.close();
        }
      },
    );

    test(
      'Queue drains in order and YOLO uses the session contract (legacy=$legacy)',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final server = FixtureServer(legacy: legacy)..holdResponse = true;
        await server.start();
        final store = ChatStore(
          await SharedPreferences.getInstance(),
          allowLocalHttp: true,
        );
        try {
          await store.configure(
            ConnectionSettings(url: server.url, username: 'fixture'),
            'fixture-only',
          );
          await store.newConversation();
          final c = store.active!;
          expect(await store.sessionYolo(c), false);
          expect(await store.sessionYolo(c, value: true), true);
          expect(await store.sessionYolo(c), true);
          expect(await store.sessionYolo(c, value: false), false);
          expect(await store.sessionYolo(c), false);
          expect(server.methods.contains('config.get'), !legacy);

          store.setDraft('Primeira');
          await store.send();
          for (final message in ['Segunda', 'Remover', 'Urgente', 'Terceira']) {
            store.setDraft(message);
            store.enqueue();
          }
          store.removeQueuedMessage(c, 1, 'Remover');
          server.steerResult = {'status': 'rejected', 'delivered': false};
          expect(
            await store.steerQueuedMessage(c, 1, 'Urgente'),
            contains('ficou na fila'),
          );
          expect(c.queuedMessages, ['Segunda', 'Urgente', 'Terceira']);
          server.steerResult = {};
          expect(await store.steerQueuedMessage(c, 1, 'Urgente'), isNull);
          expect(Conversation.fromJson(c.toJson()).unresolvedText, 'Urgente');
          expect(
            store.hasUnconfirmedSteer(
              Conversation.fromJson({
                ...c.toJson(),
                'outbox_phase': 'redirecting',
              }),
            ),
            isTrue,
          );
          expect(c.unresolvedInput, isNotNull);
          expect(await store.steerQueuedMessage(c, 0, 'Segunda'), isNull);
          expect(server.steers, hasLength(2));
          await store.acknowledgeUncertain(requeueSteer: true);
          server.steerResult = {'status': 'queued'};
          expect(
            await store.steerQueuedMessage(c, 0, 'Urgente'),
            'O Hermes recebeu a instrução.',
          );
          expect(server.steers.last, {
            'session_id': c.wireId,
            'profile': 'default',
            'text': 'Urgente',
            if (!legacy) 'execution_generation': c.generation,
          });
          expect(server.methods, isNot(contains('session.interrupt')));
          expect(server.submissions, 1);
          expect(Conversation.fromJson(c.toJson()).queuedMessages, [
            'Segunda',
            'Terceira',
          ]);
          store.setDraft('Segunda');
          final ws = server.sockets.single;
          server.event(ws, 'message.complete', c.wireId, {'text': 'Um'});
          await until(
            () => server.submissions == 2 && c.unresolvedInput == null,
          );
          expect(c.draft, 'Segunda');
          server.event(ws, 'message.complete', c.wireId, {'text': 'Dois'});
          await until(
            () => server.submissions == 3 && c.unresolvedInput == null,
          );
          expect(c.queuedMessages, isEmpty);
          expect(server.histories[c.historyId]!.map((m) => m['content']), [
            'Primeira',
            'Segunda',
            'Terceira',
          ]);
        } finally {
          await store.disconnect();
          store.dispose();
          await server.close();
        }
      },
    );
  }

  test('Installed legacy contract: separate IDs, retained tool activity, lost ACK reconciliation and no automatic resend', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true);
    await server.start();
    final store = ChatStore(
      await SharedPreferences.getInstance(),
      allowLocalHttp: true,
    );
    try {
      await store.configure(
        ConnectionSettings(url: server.url, username: 'fixture'),
        'fixture-only',
      );
      expect(store.connected, isTrue, reason: store.error);
      await store.newConversation();
      final c = store.active!;
      expect(c.wireId, isNot(c.historyId));
      store.setDraft('First legacy prompt');
      await store.send();
      await until(() => !c.running);
      expect(c.messages.where((m) => m.role == 'assistant'), hasLength(1));
      expect(c.messages.last.activities.single['complete'], isTrue);
      server.disconnectOnSubmit = true;
      store.setDraft('Lost ACK legacy prompt');
      await store.send();
      expect(c.unresolvedInput, isNotNull);
      await until(
        () => store.connected && !store.connecting && c.unresolvedInput == null,
      );
      expect(server.submissions, 2);
      expect(
        server.histories[c.historyId]!.where(
          (m) => m['content'] == 'Lost ACK legacy prompt',
        ),
        hasLength(1),
      );
      expect(c.draft, isEmpty);
      final external = store.conversations.firstWhere(
        (c) => c.source == 'telegram',
      );
      await store.open(external);
      final before = server.methods.length;
      await store.send();
      await store.interrupt();
      expect(server.methods.length, before);
    } finally {
      await store.disconnect();
      store.dispose();
      await server.close();
    }
  });
  test('Tool progress off recovers real persisted steps without replacing transcript or resubmitting', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true)..suppressToolEvents = true;
    await server.start();
    final store = ChatStore(
      await SharedPreferences.getInstance(),
      allowLocalHttp: true,
    );
    try {
      await store.configure(
        ConnectionSettings(url: server.url, username: 'fixture'),
        'fixture-only',
      );
      await store.newConversation();
      final c = store.active!;
      store.setDraft('Public quiet-progress test');
      await store.send();
      await until(
        () =>
            !c.running &&
            c.messages.last.activities.any((a) => a['tool_id'] == 'quiet-tool'),
      );
      expect(c.messages, hasLength(2));
      expect(
        c.messages.last.text,
        'Resposta confirmada pelo servidor de teste.',
      );
      expect(c.messages.last.activities.last['output'], 'QUIET_OK');
      expect(
        c.messages.last.activities.last['args'],
        contains('printf QUIET_OK'),
      );
      expect(c.messages.last.workEndedAt, isNotNull);
      expect(server.submissions, 1);
    } finally {
      await store.disconnect();
      store.dispose();
      await server.close();
    }
  });
  test('Enabled profile display flags reach new and resumed own runtimes without touching external sessions', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true)
      ..displayConfig = {'tool_progress': 'verbose', 'show_reasoning': true};
    await server.start();
    final store = ChatStore(
      await SharedPreferences.getInstance(),
      allowLocalHttp: true,
    );
    try {
      await store.configure(
        ConnectionSettings(url: server.url, username: 'fixture'),
        'fixture-only',
      );
      await store.newConversation();
      final c = store.active!;
      expect(server.configWrites.map((p) => (p['key'], p['value'])), [
        ('verbose', 'verbose'),
        ('reasoning', 'show'),
      ]);
      expect(
        server.configWrites.every(
          (p) =>
              p['session_id'] == c.wireId &&
              p['profile'] == 'default' &&
              p['scope'] == 'session',
        ),
        true,
      );
      server.configWrites.clear();
      await store.open(c);
      expect(server.configWrites, hasLength(2));
      final ws = server.sockets.single;
      server.event(ws, 'message.start', c.wireId, {});
      server.event(ws, 'reasoning.delta', c.wireId, {
        'text': 'Provided reasoning',
      });
      server.event(ws, 'tool.start', c.wireId, {
        'tool_id': 'live',
        'name': 'terminal',
        'args': {'command': 'printf LIVE'},
      });
      server.event(ws, 'tool.progress', c.wireId, {
        'tool_id': 'live',
        'name': 'terminal',
        'message': 'Working',
        'percent': 50,
      });
      await until(
        () =>
            c.messages.isNotEmpty &&
            c.messages.last.activities.any((a) => a['progress'] != null),
      );
      expect(c.running, true);
      expect(c.messages.last.activities.last['complete'], false);
      expect(c.messages.last.activities.last['progress']['percent'], 50);
      expect(c.messages.last.activities.first['output'], 'Provided reasoning');
      server.configWrites.clear();
      await store.open(
        store.conversations.firstWhere((c) => c.source == 'telegram'),
      );
      expect(server.configWrites, isEmpty);
    } finally {
      await store.disconnect();
      store.dispose();
      await server.close();
    }
  });
  test(
    'Hidden rows advance pagination without appearing in the transcript',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final server = FixtureServer(legacy: true);
      await server.start();
      final store = ChatStore(
        await SharedPreferences.getInstance(),
        allowLocalHttp: true,
      );
      try {
        await store.configure(
          ConnectionSettings(url: server.url, username: 'fixture'),
          'fixture-only',
        );
        await store.newConversation();
        final c = store.active!;
        server.histories[c.historyId] = List.generate(
          250,
          (i) => {
            'row_id': i + 1,
            'role': 'assistant',
            'content': i.isEven ? 'HIDDEN_MODEL_ONLY_$i' : 'Visible $i',
            if (i.isEven) 'display_kind': 'hidden',
          },
        );
        await store.open(c);
        await store.loadOlder();
        await store.loadOlder();
        expect(c.hasOlder, isFalse);
        expect(c.messages, hasLength(125));
        expect(
          c.messages.any((m) => m.text.contains('HIDDEN_MODEL_ONLY')),
          isFalse,
        );
        expect(c.messages.first.text, 'Visible 1');
      } finally {
        await store.disconnect();
        store.dispose();
        await server.close();
      }
    },
  );
  test('Compression tip retains archived ancestor turns in own and read-only histories', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true);
    await server.start();
    final store = ChatStore(
      await SharedPreferences.getInstance(),
      allowLocalHttp: true,
    );
    try {
      await store.configure(
        ConnectionSettings(url: server.url, username: 'fixture'),
        'fixture-only',
      );
      await store.newConversation();
      final own = store.active!;
      for (final root in [own.id, 'external-parent']) {
        final tip = '$root-tip';
        server.compressionTips[root] = tip;
        server.ancestors[tip] = root;
        server.histories[root] = [
          {
            'row_id': 1,
            'role': 'user',
            'content': 'MODEL_ONLY_COMPACTION_WRAPPER',
            'display_content': 'Before compression',
            '_fixture_compacted': true,
          },
          {
            'row_id': 2,
            'role': 'assistant',
            'content': 'Archived answer',
            '_fixture_compacted': true,
          },
        ];
        server.histories[tip] = [
          {'row_id': 3, 'role': 'user', 'content': 'After compression'},
          {'row_id': 4, 'role': 'assistant', 'content': 'Current answer'},
        ];
      }
      await store.open(own);
      expect(own.historyId, '${own.id}-tip');
      expect(own.messages, hasLength(4));
      expect(own.messages.first.text, 'Before compression');
      expect(store.canWrite, isTrue);
      server.searchResults = [
        {
          'session_id': '${own.id}-tip',
          'lineage_root': own.id,
          'title': 'Compressed own chat',
          'source': 'gui',
        },
      ];
      await store.searchRemote('archived detail');
      expect(store.visibleConversations, contains(own));
      expect(
        store.conversations.where(
          (c) => [own.id, '${own.id}-tip'].contains(c.id),
        ),
        hasLength(1),
      );
      expect(own.owned, isTrue);
      store.setQuery('');
      final external = Conversation(
        id: 'external-parent',
        title: 'External compressed history',
        source: 'cli',
      );
      store.conversations.add(external);
      await store.open(external);
      expect(external.historyId, 'external-parent-tip');
      expect(external.messages, hasLength(4));
      expect(store.canWrite, isFalse);
    } finally {
      await store.disconnect();
      store.dispose();
      await server.close();
    }
  });
  test('Own long history resumes with bounded REST pages', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FixtureServer(legacy: true);
    await server.start();
    final store = ChatStore(
      await SharedPreferences.getInstance(),
      allowLocalHttp: true,
    );
    try {
      await store.configure(
        ConnectionSettings(url: server.url, username: 'fixture'),
        'fixture-only',
      );
      await store.newConversation();
      final c = store.active!;
      server.histories[c.historyId] = List.generate(
        250,
        (i) => {
          'row_id': i + 1,
          'role': i.isEven ? 'user' : 'assistant',
          'content': 'Public row $i',
        },
      );
      await store.open(c);
      expect(server.resumeParams.last['defer_history'], isTrue);
      expect(c.messages, hasLength(100));
      expect(c.messages.first.text, 'Public row 150');
      expect(c.hasOlder, isTrue);
      await store.loadOlder();
      await store.loadOlder();
      expect(c.messages, hasLength(250));
      expect(c.messages.first.text, 'Public row 0');
      expect(c.hasOlder, isFalse);
      expect(store.canWrite, isTrue);
    } finally {
      await store.disconnect();
      store.dispose();
      await server.close();
    }
  });
  test(
    'Files remain local until Send; model switches require session scope',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final server = FixtureServer(legacy: true);
      await server.start();
      final store = ChatStore(
        await SharedPreferences.getInstance(),
        allowLocalHttp: true,
      );
      final directory = await Directory.systemTemp.createTemp(
        'hermes-test-attachment',
      );
      try {
        await store.configure(
          ConnectionSettings(url: server.url, username: 'fixture'),
          'fixture-only',
        );
        await store.newConversation();
        final file = await File('${directory.path}/fixture.txt')
            .writeAsString('Public test fixture');
        store.active!.attachments.add(
          DraftAttachment(
            path: file.path,
            name: 'fixture.txt',
            size: 19,
            image: false,
          ),
        );
        await store.save();
        expect(server.attachmentUploads, 0);
        expect(
          await store.selectModel({'provider': 'fixture', 'model': 'test'}),
          isTrue,
        );
        await store.selectEffort('high');
        expect(store.active!.effort, 'high');
        await Future.wait([store.send(), store.send()]);
        await until(() => !store.active!.running);
        expect(server.attachmentUploads, 1);
        expect(server.submissions, 1);
        expect(store.active!.attachments, isEmpty);
        expect(
          server.histories[store.active!.historyId]!.first['content'],
          '@file:fixture.txt',
        );
        final second = await File('${directory.path}/second.txt')
            .writeAsString('Second public fixture');
        store.active!.attachments.add(
          DraftAttachment(
            path: second.path,
            name: 'second.txt',
            size: 21,
            image: false,
          ),
        );
        store.setDraft('Draft with file and lost acknowledgment');
        server.disconnectOnSubmit = true;
        await store.send();
        await until(
          () =>
              store.connected &&
              !store.connecting &&
              store.active!.unresolvedInput == null,
        );
        expect(server.submissions, 2);
        expect(server.attachmentUploads, 2);
        expect(store.active!.draft, isEmpty);
        expect(store.active!.attachments, isEmpty);
      } finally {
        await store.disconnect();
        store.dispose();
        await server.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
