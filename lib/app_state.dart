import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_store.dart';

final chatStoreProvider = Provider<ChatStore>(
  (ref) => throw StateError('ChatStore must be supplied by the app'),
);

class ChatRevision extends Notifier<int> {
  @override
  int build() {
    final store = ref.watch(chatStoreProvider);
    void changed() {
      if (ref.mounted) state++;
    }

    store.addListener(changed);
    ref.onDispose(() => store.removeListener(changed));
    return 0;
  }
}

final chatRevisionProvider = NotifierProvider<ChatRevision, int>(
  ChatRevision.new,
);

class AppThemeMode extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final value = ref.read(chatStoreProvider).prefs.getString('theme');
    return ThemeMode.values.where((m) => m.name == value).firstOrNull ??
        ThemeMode.system;
  }

  Future<void> select(ThemeMode value) async {
    state = value;
    await ref.read(chatStoreProvider).prefs.setString('theme', value.name);
  }
}

final themeModeProvider = NotifierProvider<AppThemeMode, ThemeMode>(
  AppThemeMode.new,
);
