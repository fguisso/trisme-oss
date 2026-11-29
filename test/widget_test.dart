import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/models.dart';

void main() {
  test('Only HTTPS or explicit local test origins are allowed', () {
    expect(
      ConnectionSettings.validate('https://hermes.example/').toString(),
      'https://hermes.example',
    );
    for (final url in [
      'http://hermes.example',
      'https://user:pass@example.com',
      'https://example.com?token=secret',
      'file:///etc/passwd',
      'https://example.com/#secret',
    ]) {
      expect(() => ConnectionSettings.validate(url), throwsFormatException);
    }
    expect(
      () => ConnectionSettings.validate('http://127.0.0.1:9119'),
      throwsFormatException,
    );
    expect(
      ConnectionSettings.validate(
        'http://127.0.0.1:9119',
        allowLocalHttp: true,
      ).host,
      '127.0.0.1',
    );
    expect(
      () => ConnectionSettings.validate(
        'http://203.0.113.10',
        allowLocalHttp: true,
      ),
      throwsFormatException,
    );
  });
  testWidgets('Offline preview explains connection and never enables sending', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore(await SharedPreferences.getInstance());
    await tester.pumpWidget(HermesApp(store: store));
    expect(find.text('Uma conversa.\nO seu Hermes.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview')));
    await tester.pumpAndSettle();
    expect(find.text('Prévia offline'), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('send'))).onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
  testWidgets(
    'Onboarding stays usable on a narrow screen while keyboard closes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(384, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final store = ChatStore(await SharedPreferences.getInstance());
      await tester.pumpWidget(HermesApp(store: store));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('preview')));
      await tester.tap(find.byKey(const Key('preview')));
      await tester.pumpAndSettle();
      expect(find.text('Prévia offline'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );
  testWidgets('Session drafts survive switching and a new store instance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = ChatStore(prefs);
    store.settings = const ConnectionSettings(
      url: 'https://hermes.example',
      username: 'a',
    );
    final first = Conversation(id: 'one', title: 'Primeira', owned: true);
    final second = Conversation(id: 'two', title: 'Segunda', owned: true);
    store.conversations.addAll([first, second]);
    await store.open(first);
    store.setDraft('rascunho da primeira');
    store.setScroll(120);
    await store.open(second);
    store.setDraft('rascunho da segunda');
    await store.save();
    expect(first.draft, 'rascunho da primeira');
    expect(first.scrollOffset, 120);
    expect(second.draft, 'rascunho da segunda');
    expect(store.canWrite, isFalse);
    await prefs.setString(
      'connection',
      '{"url":"https://hermes.example","username":"a","profile":"default"}',
    );
    final restored = ChatStore(prefs);
    await restored.initialize(autoConnect: false);
    expect(restored.active?.draft, 'rascunho da segunda');
    expect(restored.conversations.first.scrollOffset, 120);
    expect(restored.conversations.first.draft, 'rascunho da primeira');
    restored.dispose();
    store.dispose();
  });
  testWidgets('Programmatic draft changes reach the visible composer', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore(await SharedPreferences.getInstance());
    store.settings = const ConnectionSettings(url: 'https://hermes.example');
    store.connected = true;
    store.active = Conversation(
      id: 'draft-events',
      title: 'Draft events',
      owned: true,
    )..attached = true;
    await tester.pumpWidget(HermesApp(store: store));
    await tester.pumpAndSettle();
    store.setDraft('Texto atualizado por uma ação do app');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer')))
          .controller!
          .text,
      'Texto atualizado por uma ação do app',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
  testWidgets(
    'Cold navigation restores reading position after asynchronous history hydration',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = ChatStore(await SharedPreferences.getInstance());
      store.settings = const ConnectionSettings(url: 'https://hermes.example');
      final c = Conversation(
        id: 'cold-history',
        title: 'Restored conversation',
        owned: true,
      )..scrollOffset = 450;
      store.active = c;
      store.conversations.add(c);
      await tester.pumpWidget(HermesApp(store: store));
      await tester.pumpAndSettle();
      // The privacy-preserving cache has no transcript until the server returns.
      expect(
        find.byKey(const ValueKey('transcript-cold-history')),
        findsNothing,
      );
      c.messages = List.generate(
        40,
        (i) => ChatMessage(
          id: 'row-$i',
          role: i.isEven ? 'user' : 'assistant',
          text:
              'Public history row $i. Restored from the server, never a persistent transcript cache.',
        ),
      );
      c.loaded = true;
      store.setDraft('Preserved draft');
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('transcript-cold-history'));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      );
      expect(scrollable.position.pixels, closeTo(450, .1));
      expect(c.scrollOffset, closeTo(450, .1));
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );
  testWidgets('Editing the middle of a draft preserves the keyboard caret', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = ChatStore(await SharedPreferences.getInstance());
    store.settings = const ConnectionSettings(url: 'https://hermes.example');
    final c = Conversation(
      id: 'caret-fixture',
      title: 'Draft editing',
      owned: true,
    )..draft = 'Antes depois';
    store.active = c;
    store.conversations.add(c);
    await tester.pumpWidget(HermesApp(store: store));
    await tester.pumpAndSettle();
    final composer = find.byKey(const Key('composer'));
    await tester.showKeyboard(composer);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'Antes Xdepois',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    expect(c.draft, 'Antes Xdepois');
    expect(
      tester.widget<TextField>(composer).controller!.selection.baseOffset,
      7,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}
