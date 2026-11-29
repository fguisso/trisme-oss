import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/app_state.dart';
import 'package:hermes_droid/approval_card.dart';
import 'package:hermes_droid/cron_status.dart';
import 'package:hermes_droid/field_label.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/management_screens.dart';
import 'package:hermes_droid/message_tile.dart';
import 'package:hermes_droid/model_effort_sheet.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/session_yolo_tile.dart';
import 'package:hermes_droid/skill_suggestions.dart';
import 'package:hermes_droid/status_motion.dart';
import 'package:hermes_droid/tool_presentation.dart';
import 'package:hermes_droid/voice.dart';

import 'support/issue_fakes.dart';

class ConnectionCaptureStore extends IssueStore {
  int configurations = 0;
  ConnectionCaptureStore(super.prefs);
  @override
  Future<void> configure(ConnectionSettings next, String password) async {
    configurations++;
    settings = next;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('#9 HTTP consent is bound to origin, scheme and port; invalid URLs stay rejected', () {
    for (final address in [
      'http://192.0.2.12:8123/base',
      'http://127.0.0.1:9000',
      'http://[::1]:9000/base',
      'https://hermes.example:443/base',
    ]) {
      final uri = Uri.parse(address);
      expect(
        ConnectionSettings.validate(
          address,
          httpConsentOrigin: uri.origin,
        ).toString(),
        uri.toString(),
      );
      if (uri.scheme == 'http') {
        expect(
          () => ConnectionSettings.validate(address),
          throwsFormatException,
        );
        expect(
          () => ConnectionSettings.validate(
            address,
            httpConsentOrigin: 'http://other.example',
          ),
          throwsFormatException,
        );
        final settings = ConnectionSettings(
          url: address,
          httpConsentOrigin: uri.origin,
        );
        expect(
          ConnectionSettings.fromJson(jsonDecode(jsonEncode(settings.toJson())))
              .httpConsentOrigin,
          uri.origin,
        );
      }
    }
    for (final address in [
      'https://a:0',
      'https://a:65536',
      'http://user:pass@host',
      'https://host?token=x',
      'https://host/#fragment',
      'file:///tmp/a',
      'https://bad%20host',
    ]) {
      expect(
        () => ConnectionSettings.validate(
          address,
          httpConsentOrigin: 'http://host',
        ),
        throwsFormatException,
      );
    }
  });
  testWidgets(
    '#9 form requires origin consent before submitting credentials and retains protocol warning',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final s = ConnectionCaptureStore(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => ConnectionSheet(store: s),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('server_url')),
        'http://198.51.100.15:8123/base',
      );
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.ensureVisible(find.byKey(const Key('save_connection')));
      await tester.tap(find.byKey(const Key('save_connection')));
      await tester.pumpAndSettle();
      expect(s.configurations, 0);
      expect(find.text('Usar conexão sem criptografia?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(s.configurations, 0);
      expect(find.textContaining('Conexão sem criptografia.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('save_connection')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar HTTP neste servidor'));
      await tester.pumpAndSettle();
      expect(s.configurations, 1);
      expect(s.settings!.httpConsentOrigin, 'http://198.51.100.15:8123');
      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  test('#12 ranking counts invocations only, deduplicates and filters profile eligibility', () {
    final catalog = [
      for (var i = 0; i < 8; i++)
        {'name': 's$i', 'enabled': true, 'use_count': i, 'usage': 100 - i},
      {'name': 'disabled', 'enabled': false, 'use_count': 100},
      {'name': 'other', 'enabled': true, 'profile': 'other', 'use_count': 100},
      {'name': 'archived', 'enabled': true, 'archived': true, 'use_count': 100},
      {'name': 's7', 'enabled': true, 'use_count': 999},
    ];
    expect(chooseSkills(catalog, 'default').map((s) => s['name']), [
      's7',
      's6',
      's5',
      's4',
    ]);
    final aggregate = [
      for (var i = 0; i < 10; i++) {'name': 's$i', 'enabled': true, 'usage': i},
    ];
    final random = chooseSkills(aggregate, 'default', random: Random(1));
    expect(random.length, 4);
    expect(random.map((s) => s['name']).toSet().length, 4);
    expect(
      random.map((s) => s['name']).toList(),
      isNot(['s9', 's8', 's7', 's6']),
    );
  });
  test('#15 cron precedence and unknown metadata never invent health', () {
    final cases = <(Json, CronState)>[
      ({'enabled': false, 'last_error': 'private'}, CronState.paused),
      (
        {'enabled': true, 'state': 'paused', 'last_status': 'failed'},
        CronState.paused,
      ),
      ({'enabled': true, 'state': 'completed'}, CronState.completed),
      ({'enabled': false, 'state': 'completed'}, CronState.completed),
      ({'enabled': true, 'last_status': 'success'}, CronState.active),
      ({'enabled': true, 'last_status': 'failed'}, CronState.executionFailed),
      ({'enabled': true, 'last_error': 'private'}, CronState.executionFailed),
      (
        {'enabled': true, 'last_delivery_error': 'private'},
        CronState.deliveryFailed,
      ),
      (
        {'enabled': true, 'last_status': 'delivery_failed'},
        CronState.deliveryFailed,
      ),
      ({'enabled': true}, CronState.neverRun),
      ({}, CronState.unknown),
      ({'enabled': true, 'last_status': 'unexpected'}, CronState.unknown),
    ];
    for (final (data, expected) in cases) {
      expect(cronState(data), expected);
    }
  });
  test('#5 native family adapters preserve malformed/unknown data and error verdicts', () {
    final calls = <(String, Json, ToolFamily)>[
      ('terminal', {'command': 'printf synthetic'}, ToolFamily.terminal),
      ('execute_code', {'code': 'print(1)'}, ToolFamily.terminal),
      ('read_file', {'path': '/synthetic/a'}, ToolFamily.read),
      ('search_files', {'pattern': 'fixture'}, ToolFamily.search),
      ('web_search', {'query': 'synthetic'}, ToolFamily.search),
      ('web_extract', {'url': 'https://example.com'}, ToolFamily.search),
      ('patch', {'path': 'a'}, ToolFamily.edit),
      ('write_file', {'path': 'a'}, ToolFamily.edit),
      ('delegate_task', {'task': 'Synthetic task'}, ToolFamily.delegate),
      ('skills_list', {}, ToolFamily.skills),
      ('skill_view', {'name': 'synthetic'}, ToolFamily.skills),
      (
        'skill_manage',
        {'name': 'synthetic', 'action': 'edit'},
        ToolFamily.skills,
      ),
      ('mcp_terminal', {'command': 'test'}, ToolFamily.generic),
    ];
    for (final (name, args, family) in calls) {
      for (final encoded in [false, true]) {
        final p = ToolPresentation({
          'name': name,
          'args': encoded ? jsonEncode(args) : args,
          'output': jsonEncode({'exit_code': 2, 'stdout': 'synthetic'}),
          'complete': true,
        });
        expect(p.family, family);
        expect(p.failed, true);
        expect(p.status, 'Falhou');
        expect(p.output, 'synthetic');
      }
    }
    expect(
      ToolPresentation({
        'name': 'terminal',
        'args': '{partial',
        'output': 'literal',
      }).family,
      ToolFamily.generic,
    );
    expect(
      ToolPresentation({'error': false, 'is_error': false, 'complete': true})
          .failed,
      false,
    );
    expect(
      ToolPresentation({'is_error': true, 'complete': false}).status,
      'Falhou',
    );
    expect(ToolPresentation({'status': 'interrupted'}).status, 'Interrompido');
  });
  test('#2 YOLO reads and confirms server state without global or cross-session writes', () async {
    final s = await issueStore();
    final g = s.gateway as IssueGateway;
    final c = s.active!;
    expect(await s.sessionYolo(c), false);
    expect(await s.sessionYolo(c, value: true), true);
    final other = Conversation(id: 'other', title: 'Other', owned: true)
      ..attached = true;
    s.active = other;
    s.conversations.add(other);
    expect(await s.sessionYolo(other), false);
    expect(g.yolo[c.wireId], '1');
    expect(g.yolo[other.wireId], isNull);
    expect(
      g.calls
          .where((c) => c['method'] == 'config.set')
          .single
          .containsKey('scope'),
      true,
    );
    await expectLater(s.sessionYolo(c, value: false), throwsException);
    other.owned = false;
    await expectLater(s.sessionYolo(other, value: true), throwsException);
    s.dispose();
  });
  for (final canonical in [true, false]) {
    test(
      '#3 offered session approval preserves prompt and generation (canonical=$canonical)',
      () async {
        final s = await issueStore();
        final g = s.gateway as IssueGateway;
        final c = s.active!;
        final approval = Approval('prompt-exact', c.id, {
          'choices': ['once', 'session', 'deny'],
          'execution_generation': c.generation,
        }, canonical: canonical);
        s.approvals.add(approval);
        if (canonical) {
          await s.answerChoice(approval, 'session');
          expect(g.calls.single['choice'], 'session');
          expect(g.calls.single['prompt_id'], 'prompt-exact');
          expect(g.calls.single['execution_generation'], c.generation);
        } else {
          // A legacy socket response is covered by controls_test's real fixture.
          expect(approval.choices, contains('session'));
        }
        s.approvals.clear();
        g.calls.clear();
        await s.answerChoice(approval, 'once');
        expect(g.calls, isEmpty);
        s.approvals.add(
          Approval('expired', c.id, {
            'choices': ['session'],
            'execution_generation': c.generation + 1,
          }, canonical: true),
        );
        await s.answerChoice(s.approvals.single, 'session');
        expect(g.calls, isEmpty);
        expect(s.approvals, isEmpty);
        s.dispose();
      },
    );
  }
  testWidgets('#3 only choices offered by the server are shown', (
    tester,
  ) async {
    final s = await issueStore();
    final c = s.active!;
    for (final choices in [
      ['once', 'deny'],
      ['once', 'session', 'deny'],
      ['deny'],
    ]) {
      final a = Approval('p', c.id, {'choices': choices});
      s.approvals.clear();
      s.approvals.add(a);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ApprovalCard(store: s, approval: a),
          ),
        ),
      );
      expect(
        find.text('Permitir para esta sessão'),
        choices.contains('session') ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Permitir uma vez'),
        choices.contains('once') ? findsOneWidget : findsNothing,
      );
    }
    await tester.pumpWidget(const SizedBox());
    s.dispose();
  });
  testWidgets(
    '#12 skill choice remains stable across edits, appends draft, never sends',
    (tester) async {
      final s = await issueStore();
      final g = s.gateway as IssueGateway;
      await tester.pumpWidget(HermesApp(store: s));
      await tester.pumpAndSettle();
      expect(find.text('skill-0'), findsOneWidget);
      expect(find.text('skill-4'), findsNothing);
      await tester.enterText(find.byKey(const Key('composer')), 'Anterior');
      await tester.pumpAndSettle();
      await tester.tap(find.text('skill-0'));
      await tester.pumpAndSettle();
      expect(
        s.active!.draft,
        'Anterior\nUse a skill "skill-0" para me ajudar.',
      );
      expect(s.active!.messages, isEmpty);
      expect(g.calls.where((c) => c['path'] == '/api/skills').length, 1);
      g.skills = [
        {'name': 'atualizada', 'enabled': true},
      ];
      await tester.tap(find.byTooltip('Atualizar skills'));
      await tester.pumpAndSettle();
      expect(find.text('atualizada'), findsOneWidget);
      expect(find.text('skill-0'), findsNothing);
      expect(g.calls.where((c) => c['path'] == '/api/skills').length, 2);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#2 enabling YOLO requires explicit confirmation and shows acknowledged value',
    (tester) async {
      final s = await issueStore();
      final g = s.gateway as IssueGateway;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SessionYoloTile(store: s, conversation: s.active!),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Desativado'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(g.yolo, isEmpty);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(g.yolo, isEmpty);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ativar YOLO'));
      await tester.pumpAndSettle();
      expect(find.text('Ativado'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets('The composer can queue and remove text while Hermes responds', (
    tester,
  ) async {
    final store = await issueStore();
    final gateway = store.gateway as IssueGateway;
    store.active!.running = true;
    await tester.pumpWidget(HermesApp(store: store));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(
      find.byKey(const Key('composer')),
      'Próxima mensagem',
    );
    await tester.pump();
    expect(find.byTooltip('Interromper resposta'), findsOneWidget);
    await tester.tap(find.byTooltip('Adicionar mensagem à fila'));
    await tester.pump();
    expect(store.active!.draft, isEmpty);
    expect(find.text('Próxima mensagem'), findsOneWidget);
    expect(
      gateway.calls.where((call) => call['method'] == 'prompt.submit'),
      isEmpty,
    );
    expect(find.byIcon(Icons.format_list_bulleted_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('Opções da mensagem na fila'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Enviar direto'), findsOneWidget);
    await tester.tap(find.text('Cancelar mensagem'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.active!.queuedMessages, isEmpty);
    await tester.enterText(
      find.byKey(const Key('composer')),
      'Mensagem urgente',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Adicionar mensagem à fila'));
    await tester.pump();
    await tester.tap(find.byTooltip('Opções da mensagem na fila'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Enviar direto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.active!.queuedMessages, isEmpty);
    expect(store.active!.running, true);
    expect(
      gateway.calls.singleWhere(
        (call) => call['method'] == 'session.steer',
      )['text'],
      'Mensagem urgente',
    );
    expect(find.text('O Hermes recebeu a instrução.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets(
    'Markdown quotes use colors with readable contrast in both themes',
    (tester) async {
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: trismeTheme(brightness),
            themeAnimationDuration: Duration.zero,
            home: const Scaffold(body: SafeMarkdown(data: '> Trecho citado')),
          ),
        );
        final styles = tester
            .widget<MarkdownBody>(find.byType(MarkdownBody))
            .styleSheet!;
        final background = styles.blockquoteDecoration! as BoxDecoration;
        expect(
          background.color,
          trismeTheme(brightness).colorScheme.surfaceContainerHighest,
        );
        final luminances = [
          background.color!.computeLuminance(),
          styles.p!.color!.computeLuminance(),
        ]..sort();
        expect(
          (luminances.last + .05) / (luminances.first + .05),
          greaterThan(4.5),
        );
        expect(find.text('Trecho citado'), findsOneWidget);
      }
    },
  );

  testWidgets('#4 assistant footer keeps only Copy with working feedback', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final s = await issueStore();
    s.active!.messages.add(
      ChatMessage(id: 'm', role: 'assistant', text: 'Resposta sintética'),
    );
    await tester.pumpWidget(HermesApp(store: s));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Compartilhar mensagem'), findsNothing);
    expect(find.byTooltip('Detalhes da resposta'), findsNothing);
    await tester.tap(find.byTooltip('Copiar resposta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byTooltip('Texto copiado'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    s.dispose();
  });
  for (final dark in [false, true]) {
    testWidgets(
      '#8 #14 labels stay outside inputs with large text and keyboard (dark=$dark)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final s = await issueStore();
        Widget wrap(Widget child) => MaterialApp(
          theme: ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 740),
              textScaler: TextScaler.linear(1.6),
              viewInsets: EdgeInsets.only(bottom: 240),
            ),
            child: Scaffold(body: child),
          ),
        );
        await tester.pumpWidget(wrap(ConnectionSheet(store: s)));
        await tester.pumpAndSettle();
        expect(find.byType(FieldLabel), findsNWidgets(4));
        for (final label in [
          'Endereço do servidor',
          'Usuário',
          'Senha',
          'Perfil do Hermes',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        await tester.ensureVisible(find.byKey(const Key('password')));
        await tester.enterText(
          find.byKey(const Key('password')),
          'synthetic-password',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('password')))
              .obscureText,
          true,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('Mostrar ou ocultar senha'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Mostrar ou ocultar senha'));
        await tester.pump();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('password')))
              .obscureText,
          false,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(
          wrap(
            CronEditor(
              store: s,
              job: {
                'id': 'fixture',
                'enabled': true,
                'prompt': 'Primeira linha\nSegunda linha\nTerceira linha',
                'deliver':
                    'https://example.com/a/very/long/synthetic/destination',
                'schedule': {'expr': '0 9 * * *'},
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Configuração avançada'),
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.text('Configuração avançada')),
          alignment: .4,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Configuração avançada'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('cron_repeat')));
        await tester.enterText(find.byKey(const Key('cron_repeat')), '-1');
        await tester.scrollUntilVisible(
          find.text('Salvar alterações'),
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.text('Salvar alterações')),
          alignment: .4,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar alterações'));
        await tester.pumpAndSettle();
        expect(find.text('Use um número inteiro positivo.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        s.dispose();
      },
    );
    testWidgets(
      '#10 channels animate only connected snapshots and stop on failed refresh (dark=$dark)',
      (tester) async {
        final s = await issueStore();
        final g = s.gateway as IssueGateway;
        g.channels = [
          for (final state in [
            'connected',
            'connected',
            'disabled',
            'not_configured',
            'pending_restart',
            'gateway_stopped',
            'startup_failed',
            'unknown',
          ])
            {'name': state, 'state': state},
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [chatStoreProvider.overrideWithValue(s)],
            child: MaterialApp(
              theme: ThemeData(
                brightness: dark ? Brightness.dark : Brightness.light,
              ),
              home: const ServiceScreen(section: 'channels'),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(ConnectedIndicator), findsNWidgets(2));
        g.fail = true;
        await tester.tap(find.byTooltip('Atualizar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(ConnectedIndicator), findsNothing);
        await tester.pumpWidget(const SizedBox());
        s.dispose();
      },
    );
  }
  testWidgets(
    '#15 cron indicators refresh after reload and returning from editor without exposing error details',
    (tester) async {
      final s = await issueStore();
      final g = s.gateway as IssueGateway;
      g.jobs = [
        {
          'id': 'job',
          'name': 'Cron sintético',
          'enabled': true,
          'last_status': 'failed',
          'last_error': 'PRIVATE_ERROR_DO_NOT_RENDER',
        },
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatStoreProvider.overrideWithValue(s)],
          child: MaterialApp(home: const CronsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Falha na última execução'), findsOneWidget);
      expect(find.textContaining('PRIVATE_ERROR_DO_NOT_RENDER'), findsNothing);
      g.jobs = [
        {
          'id': 'job',
          'name': 'Cron sintético',
          'enabled': false,
          'last_error': 'OLD_PRIVATE_ERROR',
        },
      ];
      await tester.tap(find.byTooltip('Atualizar crons'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pausado'), findsOneWidget);
      await tester.tap(find.text('Cron sintético'));
      await tester.pumpAndSettle();
      g.jobs = [
        {
          'id': 'job',
          'name': 'Cron sintético',
          'enabled': true,
          'state': 'completed',
        },
      ];
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Concluído'), findsOneWidget);
      expect(g.calls.where((c) => c['path'] == '/api/cron/jobs').length, 3);
      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#13 shimmer stops on completion and reduced motion, including rebuilds',
    (tester) async {
      Widget wrap(bool active, {bool reduced = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Scaffold(
            body: ActivityGroup(activities: const [], streaming: active),
          ),
        ),
      );
      await tester.pumpWidget(wrap(true));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ThinkingText), findsOneWidget);
      await tester.pumpWidget(wrap(true));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ThinkingText), findsOneWidget);
      await tester.pumpWidget(wrap(true, reduced: true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(tester.hasRunningAnimations, false);
      await tester.pumpWidget(wrap(false));
      await tester.pumpAndSettle();
      expect(find.byType(ThinkingText), findsNothing);
      expect(find.text('Trabalhou'), findsOneWidget);
      expect(tester.hasRunningAnimations, false);
    },
  );
  testWidgets(
    '#6 opening the real bottom sheet reconciles session after provider build',
    (tester) async {
      final s = await issueStore();
      s.active!.draft = 'Rascunho sintético';
      await tester.pumpWidget(HermesApp(store: s));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('model_picker')));
      await tester.pumpAndSettle();
      expect(find.text('Concluir'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#6 compact picker distinguishes identical models by provider and confirms cost',
    (tester) async {
      final s = await issueStore();
      final g = s.gateway as IssueGateway;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ModelEffortSheet(store: s)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Concluir'), findsOneWidget);
      expect(find.text('Esforço'), findsOneWidget);
      await tester.tap(find.text('Modelo'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
      g.expensive = true;
      await tester.tap(find.text('Provedor B').first);
      await tester.pumpAndSettle();
      expect(find.text('Confirmar troca de modelo?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(s.active!.provider, 'one');
      await tester.tap(find.text('Modelo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Provedor B').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar modelo'));
      await tester.pumpAndSettle();
      expect(s.active!.provider, 'two');
      expect(
        g.calls
            .where((c) => c['key'] == 'model')
            .every((c) => c['scope'] == 'session'),
        true,
      );
      await tester.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets('#11 selected drawer ink is confined to its scroll viewport', (
    tester,
  ) async {
    final s = await issueStore();
    for (var i = 0; i < 40; i++) {
      s.conversations.add(
        Conversation(id: 'c$i', title: 'Conversa fictícia $i', owned: true),
      );
    }
    await tester.pumpWidget(HermesApp(store: s));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sessions')));
    await tester.pumpAndSettle();
    final viewport = find.byKey(const Key('drawer_viewport'));
    expect(tester.widget<ClipRect>(viewport).clipBehavior, Clip.hardEdge);
    expect(
      find.descendant(of: viewport, matching: find.byType(Material)),
      findsWidgets,
    );
    await tester.drag(
      find.descendant(of: viewport, matching: find.byType(ListView)),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('drawer_new_chat')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('drawer_settings')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    s.dispose();
  });
  testWidgets(
    '#7 permission rejection shows recovery without enabling Stop or upload',
    (tester) async {
      final s = await issueStore();
      final c = s.active!..draft = 'Anterior';
      final recorder = FakeVoiceRecorder()..permitted = false;
      s.settings = const ConnectionSettings(
        url: 'http://198.51.100.15',
        httpConsentOrigin: 'http://198.51.100.15',
      );
      final capture = VoiceCapture(
        store: s,
        conversation: c,
        recorder: recorder,
      );
      await capture.start();
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VoiceBar(capture: capture, close: () => closed = true),
          ),
        ),
      );
      expect(find.text('Conexão sem criptografia'), findsOneWidget);
      expect(find.textContaining('permissão do microfone'), findsOneWidget);
      expect(find.byKey(const Key('voice_stop')), findsNothing);
      expect(c.draft, 'Anterior');
      await tester.tap(find.byTooltip('Cancelar gravação'));
      await tester.pumpAndSettle();
      expect(closed, true);
      expect((s.gateway as IssueGateway).transcriptions, 0);
      await tester.pumpWidget(const SizedBox());
      capture.dispose();
      s.dispose();
    },
  );
  test(
    '#7 recording time limit preserves audio without silent upload',
    () async {
      final s = await issueStore();
      final recorder = FakeVoiceRecorder();
      final temp = await Directory.systemTemp.createTemp('voice-limit');
      final capture = VoiceCapture(
        store: s,
        conversation: s.active!,
        recorder: recorder,
        directory: () async => temp,
        limit: const Duration(seconds: 1),
      );
      try {
        await capture.start();
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        expect(capture.phase, VoicePhase.recoverable);
        expect(recorder.stops, 1);
        expect((s.gateway as IssueGateway).transcriptions, 0);
        expect(await File(capture.path!).exists(), true);
      } finally {
        capture.dispose();
        s.dispose();
        await temp.delete(recursive: true);
      }
    },
  );
  for (final scenario in [
    'stop',
    'cancel',
    'interruption',
    'failure',
    'switched',
    'denied',
  ]) {
    test(
      '#7 one tap capture, safe recovery and original draft binding: $scenario',
      () async {
        final s = await issueStore();
        final c = s.active!..draft = 'Anterior';
        final g = s.gateway as IssueGateway;
        final temp = await Directory.systemTemp.createTemp('voice-issue');
        final recorder = FakeVoiceRecorder()..permitted = scenario != 'denied';
        final capture = VoiceCapture(
          store: s,
          conversation: c,
          recorder: recorder,
          directory: () async => temp,
        );
        try {
          await capture.start();
          if (scenario == 'denied') {
            expect(recorder.starts, 0);
            expect(c.draft, 'Anterior');
            expect(g.transcriptions, 0);
            return;
          }
          expect(recorder.starts, 1);
          expect(capture.phase, VoicePhase.recording);
          if (scenario == 'cancel') {
            await capture.cancel();
            expect(g.transcriptions, 0);
            expect(await temp.list().length, 0);
            expect(c.draft, 'Anterior');
            return;
          }
          if (scenario == 'interruption') {
            capture.didChangeAppLifecycleState(AppLifecycleState.paused);
            await Future<void>.delayed(const Duration(milliseconds: 30));
            expect(g.transcriptions, 0);
            expect(capture.phase, VoicePhase.recoverable);
            expect(await File(capture.path!).exists(), true);
            return;
          }
          if (scenario == 'failure') g.fail = true;
          if (scenario == 'switched') {
            s.active = Conversation(
              id: 'different',
              title: 'Other',
              owned: true,
            )..attached = true;
            s.conversations.add(s.active!);
          }
          await Future.wait([capture.stop(), capture.stop()]);
          expect(recorder.stops, 1);
          expect(g.transcriptions, 1);
          expect(c.messages, isEmpty);
          if (scenario == 'failure') {
            expect(c.draft, 'Anterior');
            expect(await File(capture.path!).exists(), true);
            g.fail = false;
            await capture.transcribe();
            expect(g.transcriptions, 2);
          }
          expect(c.draft, 'Anterior\nTexto transcrito sintético');
          expect(capture.phase, VoicePhase.done);
          expect(await temp.list().length, 0);
          expect(s.prefs.getString(capture.key), isNull);
          if (scenario == 'switched') expect(s.active!.draft, isEmpty);
        } finally {
          capture.dispose();
          s.dispose();
          await temp.delete(recursive: true);
        }
      },
    );
  }
}
