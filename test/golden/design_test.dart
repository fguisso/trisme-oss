@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/message_tile.dart';
import 'package:hermes_droid/approval_card.dart';
import 'package:hermes_droid/models.dart';

import '../support/issue_fakes.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Roboto')
      ..addFont(
        File('test/fonts/Roboto-Regular.ttf')
            .readAsBytes()
            .then((b) => ByteData.sublistView(b)),
      );
    await loader.load();
    final mono = FontLoader('monospace')
      ..addFont(
        File('test/fonts/Roboto-Regular.ttf')
            .readAsBytes()
            .then((b) => ByteData.sublistView(b)),
      );
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await icons.load();
    }
    await mono.load();
  });
  for (final mode in ['light', 'dark']) {
    testWidgets('ChatGPT Android conversation structure: $mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'theme': mode});
      final store = ChatStore(await SharedPreferences.getInstance());
      store.settings = const ConnectionSettings(url: 'https://hermes.example');
      store.connected = true;
      final c =
          Conversation(
              id: 'design-fixture',
              title: 'Organizar a próxima viagem',
              owned: true,
            )
            ..model = 'gpt-6-sol'
            ..attached = true;
      c.messages = [
        ChatMessage(
          id: '1',
          role: 'user',
          text: 'Como organizar as etapas da viagem?',
          timestamp: DateTime(2026, 11, 7, 10, 30),
        ),
        ChatMessage(
            id: '2',
            role: 'assistant',
            text: 'Podemos dividir em três etapas:\n\n1. Definir datas e orçamento.\n2. Comparar os trajetos.\n3. Reservar a hospedagem.\n\n```python\netapas = ["datas", "trajeto", "hospedagem"]\n```',
            timestamp: DateTime(2026, 11, 7, 10, 31),
          )
          ..activities.add({
            'tool_id': '1',
            'name': 'Organizar etapas',
            'output': 'Três etapas preparadas.',
            'complete': true,
          }),
      ];
      store.conversations.add(c);
      store.active = c;
      await tester.pumpWidget(HermesApp(store: store));
      await tester.pumpAndSettle();
      expect(find.byType(MessageTile), findsNWidgets(2));
      expect(find.byKey(const Key('new_chat')), findsOneWidget);
      expect(find.byTooltip('Copiar código'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      await expectLater(
        tester,
        meetsGuideline(const _AndroidControlsGuideline()),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('conversation-$mode.png'),
      );
      if (mode == 'light') {
        await tester.longPress(
          find.text('Como organizar as etapas da viagem?'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Sua mensagem'), findsOneWidget);
        await tester.tap(find.text('Copiar mensagem'));
        await tester.pumpAndSettle();
        expect(c.messages, hasLength(2));
        expect(c.draft, isEmpty);
        await tester.tap(find.byKey(const Key('conversation_menu')));
        await tester.pumpAndSettle();
        expect(find.text('Ocultar atividade'), findsNothing);
        await tester.tapAt(const Offset(10, 500));
        await tester.pumpAndSettle();
        expect(find.byType(ActivityGroup), findsOneWidget);
        await tester.tap(find.text('Trabalhou'));
        await tester.pumpAndSettle();
        expect(find.text('Organizar etapas'), findsOneWidget);
        expect(find.text('Três etapas preparadas.'), findsNothing);
        await tester.tap(find.text('Organizar etapas'));
        await tester.pumpAndSettle();
        expect(find.text('Três etapas preparadas.'), findsOneWidget);
        await tester.tap(find.text('Trabalhou'));
        await tester.pumpAndSettle();
        store.approvals.add(
          Approval('golden-approval', c.id, {
            'description':
                'Remover o arquivo temporário criado para este teste',
            'command': 'rm /tmp/hermes-fixture.txt',
          }),
        );
        store.setDraft('Rascunho preservado enquanto aguardo');
        await tester.pumpAndSettle();
        expect(find.byType(ApprovalCard), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('approval-card.png'),
        );
        store.approvals.clear();
        store.setDraft('');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sessions')));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('session-drawer.png'),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    });
    testWidgets('ChatGPT Android empty conversation: $mode', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'theme': mode});
      final store = ChatStore(await SharedPreferences.getInstance())
        ..settings = const ConnectionSettings(url: 'https://hermes.example')
        ..connected = true
        ..gateway = IssueGateway();
      final c = Conversation(id: 'empty', title: 'Nova conversa', owned: true)
        ..attached = true;
      store.active = c;
      store.conversations.add(c);
      await tester.pumpWidget(HermesApp(store: store));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new_chat')), findsNothing);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('empty-$mode.png'),
      );
      await tester.tap(find.text('skill-0'));
      await tester.pumpAndSettle();
      expect(c.draft, 'Use a skill "skill-0" para me ajudar.');
      expect(c.messages, isEmpty);
      expect(find.byKey(const Key('new_chat')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer')))
            .controller!
            .text,
        c.draft,
      );
      // Keep the action available for an existing history that is still loading
      // and for a first submission whose ACK has not arrived yet.
      c.messageCount = 1;
      store.setDraft(c.draft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new_chat')), findsOneWidget);
      c.messageCount = 0;
      c.unresolvedInput = 'pending-first-send';
      store.setDraft(c.draft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new_chat')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    });
  }
  testWidgets(
    'Voice transcription remains editable in the composer before explicit send',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await issueStore();
      store.active!.draft =
          'Rascunho anterior\nVamos organizar as etapas da viagem amanhã.';
      await tester.pumpWidget(HermesApp(store: store));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('voice-draft.png'),
      );
      await tester.enterText(
        find.byKey(const Key('composer')),
        'Texto corrigido',
      );
      expect(store.active!.draft, 'Texto corrigido');
      expect(store.active!.messages, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );
  testWidgets(
    'Remote images stay blocked and unsupported URI schemes never load',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SafeMarkdown(
              data: '![remote](https://tracking.example/pixel)\n\n![local](file:///private/photo.jpg)',
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.text('Carregar imagem de tracking.example'), findsOneWidget);
      expect(find.text('Imagem indisponível'), findsOneWidget);
    },
  );
  testWidgets('Large Android text and keyboard keep the composer usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore(await SharedPreferences.getInstance());
    store.settings = const ConnectionSettings(url: 'https://hermes.example');
    store.connected = true;
    store.active =
        Conversation(
            id: 'large-text',
            title: 'Conversa com fonte ampliada',
            owned: true,
          )
          ..model = 'gpt-6-sol'
          ..attached = true;
    store.active!.messages.add(
      ChatMessage(
        id: 'large-list',
        role: 'assistant',
        text: '1. Defina a prioridade do dia.\n2. Reserve um intervalo para descansar.',
      ),
    );
    await tester.pumpWidget(HermesApp(store: store));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('composer')).hitTestable(), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('conversation-large-text.png'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}

// Text selection exposes a long-press action on every Markdown line. Those
// read-only text nodes are content; buttons/links/inputs retain the platform gate.
class _AndroidControlsGuideline extends MinimumTapTargetGuideline {
  const _AndroidControlsGuideline()
    : super(
        size: const Size(48, 48),
        link: 'https://support.google.com/accessibility/android/answer/7101858',
      );
  @override
  bool shouldSkipNode(SemanticsNode node) =>
      (node.flagsCollection.isTextField && node.flagsCollection.isReadOnly) ||
      super.shouldSkipNode(node);
}
