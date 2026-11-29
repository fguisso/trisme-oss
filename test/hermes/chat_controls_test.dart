import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/models.dart';

void main() {
  test('Picker uses dashboard Models rows, excludes unrelated catalog, preserves main model', () {
    final options = <String, dynamic>{
      'provider': 'codex',
      'model': 'main',
      'providers': [
        {
          'slug': 'codex',
          'name': 'Codex',
          'models': ['main', 'used', 'unrelated', 'retired'],
          'unavailable_models': ['retired'],
        },
        {
          'slug': 'anthropic',
          'name': 'Anthropic',
          'models': ['claude'],
        },
      ],
    };
    final models = ChatStore.configuredModelOptions(options, {
      'models': [
        {'provider': 'codex', 'model': 'used'},
        {'provider': 'codex', 'model': 'used'},
        {'provider': 'codex', 'model': 'retired'},
        {'provider': 'old', 'model': 'gone'},
      ],
    });
    expect(models.map((m) => m['model']), ['main', 'used']);
    // A provider actually present in Models stays available; never hardcode Codex.
    final withClaude = ChatStore.configuredModelOptions(options, {
      'models': [
        {'provider': 'anthropic', 'model': 'claude'},
      ],
    });
    expect(withClaude.map((m) => m['model']), ['main', 'claude']);
  });
  test('Historical tools and commentary form a single collapsed work summary per turn', () {
    final rows = [
      ChatMessage.fromJson({'id': 'u', 'role': 'user', 'content': 'Test'}, 0),
      ChatMessage.fromJson({
        'id': 'a',
        'role': 'assistant',
        'content': 'Vou conferir.',
        'tool_calls': [
          {
            'id': 'call-1',
            'function': {
              'name': 'terminal',
              'arguments': '{"command":"printf TEST"}',
            },
          },
        ],
      }, 1),
      ChatMessage.fromJson({
        'id': 't',
        'role': 'tool',
        'tool_call_id': 'call-1',
        'content': 'TEST',
      }, 2),
      ChatMessage.fromJson({
        'id': 'f',
        'role': 'assistant',
        'content': 'Concluído.',
      }, 3),
      ChatMessage.fromJson({'id': 'u2', 'role': 'user', 'content': 'Next'}, 4),
    ];
    final shown = presentationMessages(rows);
    expect(shown.map((m) => m.role), ['user', 'assistant', 'user']);
    expect(shown[1].text, 'Concluído.');
    expect(shown[1].activities[0]['kind'], 'commentary');
    expect(shown[1].activities[1]['args'], contains('printf TEST'));
    expect(shown[1].activities[1]['output'], 'TEST');
    expect(shown[1].activities[1]['complete'], true);
    expect(
      rows[1].toolCalls.single['complete'],
      false,
      reason: 'Rendering must not mutate source rows',
    );
    expect(rows, hasLength(5));
  });
}
