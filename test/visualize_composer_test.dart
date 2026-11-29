import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/message_tile.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/visualize.dart';
import 'package:hermes_droid/visualize_prompt.dart';

import 'support/issue_fakes.dart';

void main() {
  test('Visualize adds render instructions once and keeps the exact draft', () {
    for (final draft in [
      '/visualize um gráfico\ncom duas séries',
      'Por favor /Visualize um diagrama',
    ]) {
      final prompt = prepareVisualizePrompt(draft);
      expect(prompt, contains('<!-- trisme-form\n'));
      expect(prompt, contains('data-trisme-field'));
      expect(prompt, endsWith(draft));
      expect(prepareVisualizePrompt(prompt), prompt);
      expect(displayVisualizePrompt(prompt), draft);
    }
    for (final literal in [
      '/ visualize estas regras',
      '/visualizer x',
      '/visualize ',
    ]) {
      expect(prepareVisualizePrompt(literal), literal);
      expect(displayVisualizePrompt(literal), literal);
    }
  });

  testWidgets('A Visualize request from history displays the short message', (
    tester,
  ) async {
    const request = '/visualize a receita';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTile(
            message: ChatMessage.fromJson({
              'role': 'user',
              'content': prepareVisualizePrompt(request),
            }, 0),
            model: 'Hermes',
          ),
        ),
      ),
    );
    expect(find.text(request), findsOneWidget);
    expect(find.textContaining('trisme-form'), findsNothing);
  });

  testWidgets('Preview loading stays in the assistant message', (tester) async {
    final requested = <VisualizeArtifact>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTile(
            message: ChatMessage(
              id: 'preview',
              role: 'assistant',
              text:
                  '```visualize\n<p>Prévia</p>\n```\n'
                  'Texto na mesma resposta.\n'
                  '::preview{file="relatorio.html" height="300"}',
            ),
            model: 'Hermes',
            loadPreview: (preview) async {
              requested.add(preview);
              throw GatewayFailure('Falha local de teste');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested.single.html, '<p>Prévia</p>');
    expect(find.text('Texto na mesma resposta.'), findsOneWidget);
    await tester.tap(find.text('relatorio.html'));
    await tester.pumpAndSettle();
    expect(requested.last.file, 'relatorio.html');
    expect(find.text('Falha local de teste'), findsNWidgets(2));
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      false,
    );
    expect(find.text('Texto na mesma resposta.'), findsOneWidget);
  });

  test(
    'Only explicit HTML previews outside ordinary code fences become cards',
    () {
      const message = '''
Antes
::preview{file="reports/summary.html"}
```markdown
::preview{file="example.html"}
```
```visualize
<button>Interação</button>
```
::preview{file="https://example.com/page.html"}
Depois''';
      final parts = splitVisualizations(message);
      expect(parts.map((part) => part.artifact?.file), [
        null,
        'reports/summary.html',
        null,
        null,
        null,
      ]);
      expect(parts[2].markdown, contains('::preview{file="example.html"}'));
      expect(parts[3].artifact?.html, '<button>Interação</button>');
      expect(parts.last.markdown, contains('https://example.com/page.html'));
      expect(
        splitVisualizations('```visualize\n<button>').single.artifact,
        isNull,
      );
    },
  );

  test(
    'Remote preview uses the session directory and the authenticated gateway',
    () async {
      final gateway = _ComposerGateway();
      const file = VisualizeArtifact.file('reports/summary.html');
      expect(
        await loadVisualization(
          file,
          gateway: gateway,
          directory: '/workspace/chat',
        ),
        '<h1>Resultado</h1>',
      );
      expect(gateway.calls.single['query'], {
        'path': '/workspace/chat/reports/summary.html',
      });
      await expectLater(
        loadVisualization(file, gateway: gateway, directory: null),
        throwsA(isA<GatewayFailure>()),
      );
      await expectLater(
        loadVisualization(
          const VisualizeArtifact.file('../private.html'),
          gateway: gateway,
          directory: '/workspace/chat',
        ),
        throwsA(isA<GatewayFailure>()),
      );
      expect(gateway.calls, hasLength(1));
      final html = buildVisualizationDocument(
        '<script>window.result = 1</script>',
        trismeTheme(Brightness.light),
      );
      expect(html, contains('sandbox="allow-scripts"'));
      expect(html, contains('default-src \'none\''));
      expect(html, isNot(contains('<script>window.result')));
      await gateway.dispose();
    },
  );

  test('Preview uses Trisme colors, sizing and SVG paths in both themes', () {
    const svg =
        '<svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="6"/></svg>';
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      final document = buildVisualizationDocument(
        svg,
        trismeTheme(brightness),
        textScaler: TextScaler.linear(1.5),
      );
      expect(document, contains('color-scheme: ${dark ? 'dark' : 'light'}'));
      expect(document, contains(dark ? '--card:#212121' : '--card:#ffffff'));
      expect(
        document,
        contains(dark ? '--button:#ececec' : '--button:#202020'),
      );
      expect(document, contains('--body-size: 21.0px'));
      expect(document, contains('--control-height: 52.0px'));
      expect(document, contains('.trisme-grid'));
      expect(document, contains('svg text:not([fill])'));
    }
    expect(
      splitVisualizations('::preview{file="mapa.svg"}').single.artifact?.file,
      'mapa.svg',
    );
  });

  testWidgets('Slash and skill menus filter and only change the draft', (
    tester,
  ) async {
    final store = await issueStore();
    final gateway = _ComposerGateway();
    store.active!.messages.add(
      ChatMessage(id: 'sample', role: 'assistant', text: 'Olá'),
    );
    store.gateway = gateway;
    await tester.pumpWidget(HermesApp(store: store));
    await tester.pumpAndSettle();
    final composer = find.byKey(const Key('composer'));
    final menu = find.byKey(const Key('composer_suggestions'));
    Finder option(String label) =>
        find.descendant(of: menu, matching: find.text(label));

    await tester.enterText(composer, '/');
    await tester.pumpAndSettle();
    expect(option('/model'), findsOneWidget);
    expect(option('/status'), findsOneWidget);
    expect(option('/visualize'), findsOneWidget);
    await tester.enterText(composer, '/mo');
    await tester.pumpAndSettle();
    expect(option('/status'), findsNothing);
    await tester.tap(option('/model'));
    await tester.pumpAndSettle();
    expect(store.active!.draft, '/model ');
    expect(menu, findsNothing);

    await tester.enterText(composer, 'Por favor /visu');
    await tester.pumpAndSettle();
    await tester.tap(option('/visualize'));
    await tester.pumpAndSettle();
    expect(store.active!.draft, 'Por favor /visualize ');
    expect(menu, findsNothing);

    for (final trigger in ['/', r'$']) {
      for (final prefix in ['', 'Por favor ']) {
        final token = '$prefix$trigger';
        await tester.enterText(composer, token);
        await tester.pumpAndSettle();
        expect(menu, findsOneWidget);
        await tester.enterText(composer, '$token ');
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(store.active!.draft, '$token ');
      }
    }

    const withCommand = 'Por favor /mode neste texto';
    await tester.enterText(composer, withCommand);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: withCommand,
        selection: TextSelection.collapsed(offset: 'Por favor /mo'.length),
      ),
    );
    await tester.pumpAndSettle();
    expect(option('/model'), findsOneWidget);
    expect(option('/status'), findsNothing);
    await tester.tap(option('/model'));
    await tester.pumpAndSettle();
    expect(store.active!.draft, 'Por favor /model neste texto');
    expect(menu, findsNothing);

    await tester.enterText(composer, 'Por favor \$skill-3');
    await tester.pumpAndSettle();
    expect(option('skill-3'), findsOneWidget);
    expect(option('skill-1'), findsNothing);
    await tester.tap(option('skill-3'));
    await tester.pumpAndSettle();
    expect(store.active!.draft, 'Por favor (use a skill "skill-3") ');
    expect(
      gateway.calls.any((call) => call['method'] == 'prompt.submit'),
      false,
    );
    expect(
      gateway.calls.where((call) => call['method'] == 'commands.catalog'),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('Slash and skill filters follow text composing in the keyboard', (
    tester,
  ) async {
    final store = await issueStore();
    store.gateway = _ComposerGateway();
    await tester.pumpWidget(HermesApp(store: store));
    final composer = find.byKey(const Key('composer'));
    final menu = find.byKey(const Key('composer_suggestions'));
    Finder option(String label) =>
        find.descendant(of: menu, matching: find.text(label));
    await tester.showKeyboard(composer);

    Future<void> type(String text, {int? composingFrom}) async {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
          composing: composingFrom == null
              ? TextRange.empty
              : TextRange(start: composingFrom, end: text.length),
        ),
      );
      await tester.pumpAndSettle();
    }

    await type('/');
    expect(option('/model'), findsOneWidget);
    await type('/v', composingFrom: 1);
    expect(option('/visualize'), findsOneWidget);
    expect(option('/model'), findsNothing);
    await type('/vis', composingFrom: 1);
    expect(option('/visualize'), findsOneWidget);
    await type('/vis ');
    expect(menu, findsNothing);
    expect(store.active!.draft, '/vis ');

    const prefix = 'Por favor ';
    const skillTrigger = '$prefix\$';
    await type(skillTrigger);
    expect(option('skill-1'), findsOneWidget);
    await type('${skillTrigger}skill-3', composingFrom: skillTrigger.length);
    expect(option('skill-3'), findsOneWidget);
    expect(option('skill-1'), findsNothing);
    await tester.tap(option('skill-3'));
    await tester.pumpAndSettle();
    expect(store.active!.draft, 'Por favor (use a skill "skill-3") ');
    expect(
      tester
          .widget<TextField>(composer)
          .controller!
          .value
          .composing
          .isCollapsed,
      isTrue,
    );
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}

class _ComposerGateway extends IssueGateway {
  @override
  Future<Json> rpc(String method, Json params, {String? requestId}) async {
    if (method == 'commands.catalog') {
      calls.add({'method': method, ...params});
      return {
        'categories': [
          {
            'name': 'Session',
            'pairs': [
              ['/model', 'Choose a model'],
              ['/status', 'Show status'],
            ],
          },
        ],
        'skills': {
          '/skill-3': {'usage': 0},
        },
      };
    }
    return super.rpc(method, params, requestId: requestId);
  }

  @override
  Future<Json> request(
    String method,
    String path, {
    Json? body,
    Map<String, String> query = const {},
  }) async {
    if (path == '/api/fs/read-text') {
      calls.add({'method': method, 'path': path, 'query': query});
      return {'text': '<h1>Resultado</h1>'};
    }
    return super.request(method, path, body: body, query: query);
  }
}
