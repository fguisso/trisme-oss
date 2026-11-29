import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/app_state.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/management_screens.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/message_tile.dart';

class FakeGateway extends HermesGateway {
  final requests = <Json>[];
  FakeGateway()
    : super(const ConnectionSettings(url: 'https://hermes.example'));
  @override
  Future<Json> request(
    String method,
    String path, {
    Json? body,
    Map<String, String> query = const {},
  }) async {
    requests.add({
      'method': method,
      'path': path,
      'body': body,
      'query': query,
    });
    if (path == '/api/sessions/search') {
      return {
        'results': [
          {'id': 'synthetic', 'title': 'Synthetic result', 'source': 'gui'},
        ],
      };
    }
    if (path == '/api/cron/jobs') {
      return {
        'items': [
          {
            'id': 'test',
            'name': 'Cron de teste',
            'prompt': 'Antes',
            'schedule': {'expr': '0 9 * * *'},
            'enabled': true,
          },
        ],
      };
    }
    return {};
  }
}

class FakeStore extends ChatStore {
  String? source;
  FakeStore(super.prefs);
  @override
  Future<void> pickAttachments({String source = 'files'}) async {
    this.source = source;
  }
}

void main() {
  Future<FakeStore> store() async {
    SharedPreferences.setMockInitialValues({});
    return FakeStore(await SharedPreferences.getInstance())
      ..settings = const ConnectionSettings(url: 'https://hermes.example')
      ..connected = true
      ..gateway = FakeGateway()
      ..active = (Conversation(id: 'test', title: 'Test', owned: true)
        ..attached = true);
  }

  testWidgets(
    'Only the composer takes focus; outside taps and conversation changes release it',
    (tester) async {
      final s = await store();
      await tester.pumpWidget(HermesApp(store: s));
      await tester.pumpAndSettle();
      final composer = find.byKey(const Key('composer'));
      FocusNode focus() => tester.widget<TextField>(composer).focusNode!;
      expect(focus().hasFocus, false);
      await tester.tap(find.text('Como posso ajudar?'));
      await tester.pumpAndSettle();
      expect(focus().hasFocus, false);
      await tester.tap(composer);
      await tester.pumpAndSettle();
      expect(focus().hasFocus, true);
      await tester.enterText(composer, 'Rascunho preservado');
      await tester.tap(find.text('Como posso ajudar?'));
      await tester.pumpAndSettle();
      expect(focus().hasFocus, false);
      expect(s.active!.draft, 'Rascunho preservado');
      await tester.tap(find.text('Como posso ajudar?'));
      await tester.pumpAndSettle();
      expect(focus().hasFocus, false);
      await tester.tap(composer);
      await tester.pumpAndSettle();
      expect(focus().hasFocus, true);
      final previous = s.active!;
      s.active = Conversation(id: 'other', title: 'Other', owned: true)
        ..draft = 'Outro rascunho';
      s.setDraft('Outro rascunho');
      await tester.pumpAndSettle();
      expect(focus().hasFocus, false);
      expect(previous.draft, 'Rascunho preservado');
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Outro rascunho',
      );
      await tester.tap(composer);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(focus().hasFocus, true);
      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      expect(focus().hasFocus, false);
      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    },
  );
  testWidgets(
    'Focus expands composer and exposes bottom controls; plus opens source menu',
    (tester) async {
      final s = await store();
      await tester.pumpWidget(HermesApp(store: s));
      await tester.pumpAndSettle();
      final composer = find.byKey(const Key('composer'));
      final collapsedHeight = tester.getSize(composer).height;
      expect(find.byKey(const Key('model_picker')), findsNothing);
      await tester.tap(composer);
      await tester.pumpAndSettle();
      expect(tester.getSize(composer).height, greaterThan(collapsedHeight));
      expect(tester.widget<TextField>(composer).focusNode!.hasFocus, true);
      expect(
        tester.getTopLeft(find.byKey(const Key('model_picker'))).dy,
        greaterThan(tester.getBottomLeft(composer).dy - 1),
      );
      await tester.enterText(composer, 'Preserve this draft');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('attachment')));
      await tester.pumpAndSettle();
      for (final item in ['Câmera', 'Fotos', 'Arquivos']) {
        expect(find.text(item), findsOneWidget);
      }
      await tester.tap(find.text('Fotos'));
      await tester.pumpAndSettle();
      expect(s.source, 'photos');
      expect(s.active!.draft, 'Preserve this draft');
      expect(s.active!.messages, isEmpty);
      await tester.tap(find.byKey(const Key('profile_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Perfis'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    },
  );
  testWidgets(
    'Copy confirmation expires without a snackbar, including repeated taps and disposal',
    (tester) async {
      var clipboardWrites = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') clipboardWrites++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageTile(
              message: ChatMessage(
                id: 'copy',
                role: 'assistant',
                text: 'Public copy fixture',
              ),
              model: 'Test',
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Copiar resposta'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(clipboardWrites, greaterThan(0));
      expect(find.byTooltip('Texto copiado'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tap(find.byTooltip('Texto copiado'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byTooltip('Texto copiado'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byTooltip('Texto copiado'), findsNothing);
      expect(find.byTooltip('Copiar resposta'), findsOneWidget);
      await tester.tap(find.byTooltip('Copiar resposta'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Cron editor writes a sparse patch to the owning profile', (
    tester,
  ) async {
    final s = await store();
    final gateway = s.gateway! as FakeGateway;
    await tester.pumpWidget(
      MaterialApp(
        home: CronEditor(
          store: s,
          job: {
            'id': 'test/id',
            'name': 'Cron',
            'prompt': 'Before',
            'schedule': {'expr': '0 9 * * *'},
            'enabled': true,
            'profile': 'secondary',
            'script': 'private unchanged script',
            'deliver': 'local',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('cron_prompt')), 'After');
    await tester.scrollUntilVisible(
      find.text('Salvar alterações'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Salvar alterações'));
    await tester.pumpAndSettle();
    final request = gateway.requests.single;
    expect(request['method'], 'PUT');
    expect(request['path'], '/api/cron/jobs/test%2Fid');
    expect(request['query'], {'profile': 'secondary'});
    expect(request['body'], {
      'updates': {'prompt': 'After'},
    });
    await tester.pumpWidget(const SizedBox.shrink());
    s.dispose();
  });
  testWidgets(
    'Full-screen search debounces and sends source filter to server',
    (tester) async {
      final s = await store();
      final gateway = s.gateway! as FakeGateway;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatStoreProvider.overrideWithValue(s)],
          child: const MaterialApp(home: SessionSearchScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('session_search_input')),
        'sentinel',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic result'), findsOneWidget);
      expect(gateway.requests.single['query'], {
        'q': 'sentinel',
        'limit': '100',
      });
      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    },
  );
}
