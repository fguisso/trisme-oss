import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/visualize_form.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_server.dart';

const _html = '''
<!-- trisme-form
{"id":"orcamento","fields":[
  {"id":"valor","label":"Orçamento","type":"number","value":1000,"min":0,"max":5000},
  {"id":"cenario","label":"Cenário","type":"text","value":"Base"}
]}
-->
<p>Simulação</p>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'A form uses a bounded data header and serializes only declared fields',
    () {
      final spec = VisualizeFormSpec.parse(_html)!;
      expect(
        VisualizeFormSpec.parse(_html.replaceAll('\n', '\r\n'))?.id,
        spec.id,
      );
      expect(VisualizeFormSpec.parse('<p>Uma prévia HTML</p>'), isNull);
      expect(
        () => VisualizeFormSpec.parse(_html.replaceAll('"cenario"', '"valor"')),
        throwsFormatException,
      );
      expect(
        () => spec.message({'valor': '6000', 'cenario': 'Base'}),
        throwsFormatException,
      );
      expect(
        spec.message({
          'valor': '1500,5',
          'cenario': 'Plano "A"',
          'action': 'send',
        }),
        'Dados do Visualize\n{"visualize":"orcamento","values":{"valor":1500.5,"cenario":"Plano \\"A\\""}}',
      );
    },
  );

  test(
    'HTML form values are complete, bounded and formatted as plain data',
    () {
      final spec = VisualizeFormSpec.parse(
        _html.replaceFirst(
          '"id":"orcamento"',
          '"id":"orcamento","source":"html"',
        ),
      )!;
      expect(spec.readsHtml, isTrue);
      expect(VisualizeFormSpec.parse(_html)!.readsHtml, isFalse);
      expect(spec.readHtmlValues('{"valor":"2000","cenario":"Plano A"}'), {
        'valor': 2000,
        'cenario': 'Plano A',
      });
      expect(spec.readHtmlValues({'valor': '1500,5', 'cenario': 'Plano B'}), {
        'valor': 1500.5,
        'cenario': 'Plano B',
      });
      for (final invalid in [
        false,
        {'valor': 1500, 'cenario': 'Base'},
        {'valor': '9000', 'cenario': 'Base'},
        {'valor': '1500'},
        {'valor': '1500', 'cenario': 'Base', 'extra': 'dados'},
        {'valor': '1500', 'cenario': 'a' * 257},
      ]) {
        expect(() => spec.readHtmlValues(invalid), throwsFormatException);
      }
    },
  );

  testWidgets(
    'The native button rejects invalid values and submits edited data',
    (tester) async {
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VisualizeForm(
              spec: VisualizeFormSpec.parse(_html)!,
              onSend: (message) async => sent.add(message),
            ),
          ),
        ),
      );
      final budget = find.byKey(const ValueKey('visualize-field-valor'));
      final scenario = find.byKey(const ValueKey('visualize-field-cenario'));
      final send = find.byKey(const ValueKey('visualize-send'));

      await tester.enterText(budget, '6000');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('O máximo é 5000.'), findsOneWidget);
      expect(sent, isEmpty);

      await tester.enterText(budget, '1500,5');
      await tester.enterText(scenario, 'Expansão');
      await tester.pumpAndSettle();
      expect(find.text('O máximo é 5000.'), findsNothing);
      expect(sent, isEmpty);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(jsonDecode(sent.single.split('\n').last), {
        'visualize': 'orcamento',
        'values': {'valor': 1500.5, 'cenario': 'Expansão'},
      });
    },
  );

  test('A direct send uses its own session and preserves identical drafts and attachments', () async {
    final oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final fixture = FixtureServer(legacy: true)..holdResponse = true;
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
      final conversation = store.active!;
      final message = VisualizeFormSpec.parse(_html)!
          .message({'valor': '1500', 'cenario': 'Expansão'});
      store.setDraft(message);
      final attachment = DraftAttachment(
        path: '/untouched.txt',
        name: 'untouched.txt',
        size: 1,
        image: false,
      );
      conversation.attachments.add(attachment);

      await store.sendVisualization(
        Conversation(id: 'other', title: 'Outra conversa', owned: true),
        message,
      );
      expect(fixture.submissions, 0);
      final first = store.sendVisualization(conversation, message);
      await store.sendVisualization(conversation, message);
      await first;

      expect(fixture.submissions, 1);
      expect(
        fixture.histories[conversation.historyId]!.single['content'],
        message,
      );
      expect(fixture.histories['telegram-external'], hasLength(2));
      expect(fixture.attachmentUploads, 0);
      expect(conversation.attachments.single, same(attachment));
      expect(conversation.draft, message);
      expect(conversation.unresolvedInput, isNull);
    } finally {
      store.dispose();
      await fixture.close();
      HttpOverrides.global = oldOverrides;
    }
  });
}
