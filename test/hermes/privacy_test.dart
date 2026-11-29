import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Persistent navigation cache excludes server transcripts but preserves drafts', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = ChatStore(prefs);
    store.settings = const ConnectionSettings(
      url: 'https://hermes.example',
      username: 'owner',
    );
    final c = Conversation(id: 'only-server-id', title: 'Session', owned: true)
      ..draft = 'unsent local draft'
      ..scrollOffset = 140
      ..messages.add(
        ChatMessage(
          id: 'row1',
          role: 'assistant',
          text: 'PRIVATE_SERVER_TRANSCRIPT',
        ),
      );
    store.conversations.add(c);
    store.active = c;
    await store.save();
    final saved = prefs.getString('cache.${store.settings!.scope}')!;
    expect(saved, isNot(contains('PRIVATE_SERVER_TRANSCRIPT')));
    expect(saved, contains('unsent local draft'));
    expect(jsonDecode(saved)['active'], c.id);
    store.dispose();
  });
  test('Legacy transcript cache is discarded on load without losing its unsent draft', () async {
    const settings = ConnectionSettings(
      url: 'https://hermes.example',
      username: 'owner',
    );
    SharedPreferences.setMockInitialValues({
      'connection': jsonEncode(settings.toJson()),
      'cache.${settings.scope}': jsonEncode({
        'active': 'a',
        'sessions': [
          {
            'id': 'a',
            'title': 'A',
            'owned': true,
            'draft': 'keep me',
            'scroll_offset': 42,
            'messages': [
              {
                'id': 'private',
                'role': 'assistant',
                'text': 'OLD_PRIVATE_TRANSCRIPT',
              },
            ],
          },
        ],
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final store = ChatStore(prefs);
    await store.initialize(autoConnect: false);
    expect(store.active!.draft, 'keep me');
    expect(store.active!.messages, isEmpty);
    await store.save();
    expect(
      prefs.getString('cache.${settings.scope}'),
      isNot(contains('OLD_PRIVATE_TRANSCRIPT')),
    );
    store.dispose();
  });
}
