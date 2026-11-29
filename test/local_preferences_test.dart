import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_droid/local_preferences.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('local-preferences');
  });

  tearDown(() => directory.delete(recursive: true));

  test('values survive reopening the file', () async {
    final preferences = await FileLocalPreferences.open(directory);
    expect(await preferences.setString('theme', 'dark'), isTrue);

    final reopened = await FileLocalPreferences.open(directory);
    expect(reopened.getString('theme'), 'dark');
  });

  test('removed values do not come back', () async {
    final preferences = await FileLocalPreferences.open(directory);
    await preferences.setString('voice.a', 'draft');
    await preferences.remove('voice.a');

    final reopened = await FileLocalPreferences.open(directory);
    expect(reopened.getString('voice.a'), isNull);
  });

  test('reads see a value before its write finishes', () async {
    final preferences = await FileLocalPreferences.open(directory);
    final write = preferences.setString('connection', 'value');

    expect(preferences.getString('connection'), 'value');
    await write;
  });

  test('the last of concurrent writes is the one persisted', () async {
    final preferences = await FileLocalPreferences.open(directory);
    await Future.wait([
      for (var i = 0; i < 20; i++) preferences.setString('cache', '$i'),
    ]);

    final reopened = await FileLocalPreferences.open(directory);
    expect(reopened.getString('cache'), '19');
  });

  test('a damaged file opens empty and accepts new values', () async {
    await File('${directory.path}/local-preferences.json').writeAsString('{');

    final preferences = await FileLocalPreferences.open(directory);
    expect(preferences.getString('theme'), isNull);
    expect(await preferences.setString('theme', 'light'), isTrue);
  });

  test('a failed write reports false', () async {
    final preferences = await FileLocalPreferences.open(directory);
    await directory.delete(recursive: true);

    expect(await preferences.setString('theme', 'dark'), isFalse);
    await directory.create();
  });
}
