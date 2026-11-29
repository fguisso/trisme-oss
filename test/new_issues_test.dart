import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/message_tile.dart';
import 'package:hermes_droid/model_effort_sheet.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/skills.dart';
import 'package:hermes_droid/status_motion.dart';
import 'package:hermes_droid/tool_presentation.dart';

import 'support/fixture_server.dart';
import 'support/issue_fakes.dart';
import 'support/new_issue_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('#17 empty ephemeral sessions are discarded; drafts and control choices survive restore', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final g = EphemeralGateway();
    final s = ChatStore(prefs)
      ..settings = g.settings
      ..gateway = g
      ..connected = true;
    await s.newConversation();
    final empty = s.active!;
    expect(g.resumed, 0);
    expect(s.error, isNull);
    await s.newConversation();
    expect(s.conversations, hasLength(1));
    expect(s.conversations, isNot(contains(empty)));
    s.setDraft('Preservar este rascunho');
    await s.selectModel({'provider': 'two', 'model': 'other'});
    await s.selectEffort('high');
    final draft = s.active!;
    await s.newConversation();
    await s.save();
    expect(s.conversations, contains(draft));
    final cache = jsonDecode(prefs.getString('cache.${g.settings.scope}')!);
    expect(cache['sessions'], hasLength(1));
    s.dispose();
    final restored = ChatStore(prefs);
    await prefs.setString('connection', jsonEncode(g.settings.toJson()));
    await restored.initialize(autoConnect: false);
    final c = restored.conversations.single;
    expect(c.draft, 'Preservar este rascunho');
    expect(c.effort, 'high');
    expect(c.model, 'other');
    expect(c.provider, 'two');
    restored.gateway = g;
    restored.connected = true;
    g.rejectCreate = true;
    await restored.open(c);
    expect(c.draft, isNotEmpty);
    expect(c.attached, false);
    expect(restored.error, isNotNull);
    g.rejectCreate = false;
    await restored.open(c);
    expect(c.attached, true);
    expect(g.resumed, 2);
    expect(g.calls.where((x) => x['key'] == 'reasoning').last['value'], 'high');
    expect(
      g.calls.where((x) => x['key'] == 'model').last['value'],
      contains('other --provider two'),
    );
    restored.dispose();
  });
  test(
    '#17 pending camera recovery and voice drafts keep empty session metadata',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final g = EphemeralGateway();
      final s = ChatStore(prefs)
        ..settings = g.settings
        ..gateway = g
        ..connected = true;
      await s.newConversation();
      final camera = s.active!;
      await prefs.setString(
        'attachment.pending',
        jsonEncode({'scope': g.settings.scope, 'id': camera.id}),
      );
      await s.save();
      expect(
        jsonDecode(prefs.getString('cache.${g.settings.scope}')!)['sessions'],
        hasLength(1),
      );
      await s.newConversation();
      expect(s.conversations, contains(camera));
      final voice = s.active!;
      await prefs.setString(
        'voice.${g.settings.scope}.${voice.id}',
        jsonEncode({'path': 'synthetic.wav'}),
      );
      await s.newConversation();
      expect(s.conversations, contains(voice));
      s.dispose();
    },
  );
  test(
    '#17 restored costly model requires confirmation before sending',
    () async {
      SharedPreferences.setMockInitialValues({});
      final g = EphemeralGateway();
      final s = ChatStore(await SharedPreferences.getInstance())
        ..settings = g.settings
        ..gateway = g
        ..connected = true;
      await s.newConversation();
      await s.selectModel({'provider': 'two', 'model': 'other'});
      final c = s.active!;
      c.attached = false;
      g.expensive = true;
      await s.open(c);
      expect(c.model, 'other');
      expect(c.attached, true);
      expect(s.canWrite, false);
      expect(s.canConfigure, true);
      expect(await s.selectModel({'provider': 'two', 'model': 'other'}), false);
      expect(
        await s.selectModel({
          'provider': 'two',
          'model': 'other',
        }, confirmed: true),
        true,
      );
      expect(s.canWrite, true);
      expect(s.error, isNull);
      s.dispose();
    },
  );
  testWidgets(
    '#17 controls open before first message without resuming history',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final g = EphemeralGateway();
      final s = ChatStore(await SharedPreferences.getInstance())
        ..settings = g.settings
        ..gateway = g
        ..connected = true;
      await s.newConversation();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ModelEffortSheet(store: s)),
        ),
      );
      await t.pumpAndSettle();
      expect(s.error, isNull);
      expect(g.resumed, 0);
      await t.tap(find.text('Esforço'));
      await t.pumpAndSettle();
      await t.tap(find.text('Alto'));
      await t.pumpAndSettle();
      expect(s.active!.effort, 'high');
      await t.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#18 picker searches full catalog, uses real ID, preserves draft and never sends',
    (t) async {
      final s = await issueStore();
      final g = SkillsGateway();
      s.gateway = g;
      s.setDraft('Texto existente');
      await t.pumpWidget(HermesApp(store: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('all_skills')));
      await t.pumpAndSettle();
      expect(find.textContaining('Skill pausada'), findsNothing);
      await t.enterText(find.byKey(const Key('skill_search')), 'Revisar texto');
      await t.pumpAndSettle();
      await t.tap(find.text('Revisar texto').last);
      await t.pumpAndSettle();
      expect(
        s.active!.draft,
        'Texto existente\nUse a skill "writing/review" para me ajudar.',
      );
      expect(s.active!.messages, isEmpty);
      expect(g.calls.where((x) => x['method'] == 'prompt.submit'), isEmpty);
      await t.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  test(
    '#18 stale profile response and offline catalogs are discarded',
    () async {
      final s = await issueStore();
      final g = SkillsGateway();
      s.gateway = g;
      g.pendingSkills = Completer<Json>();
      final old = g.pendingSkills!;
      final catalog = SkillCatalog(s);
      s.settings = const ConnectionSettings(
        url: 'https://hermes.example',
        profile: 'work',
      );
      g.pendingSkills = null;
      s.invalidateSkills();
      await Future<void>.delayed(Duration.zero);
      old.complete({
        'items': [
          {'name': 'stale', 'enabled': true},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(catalog.items.any((x) => skillId(x) == 'stale'), false);
      s.connected = false;
      s.invalidateSkills();
      await Future<void>.delayed(Duration.zero);
      expect(catalog.items, isEmpty);
      expect(catalog.error, contains('Sem conexão'));
      catalog.dispose();
      s.dispose();
    },
  );
  testWidgets('#19 toggle verifies server readback and rejects false success', (
    t,
  ) async {
    final s = await issueStore();
    final g = SkillsGateway();
    s.gateway = g;
    await t.pumpWidget(MaterialApp(home: SkillsScreen(store: s)));
    await t.pumpAndSettle();
    g.ignoreWrite = true;
    await t.tap(find.byType(Switch).first);
    await t.pumpAndSettle();
    expect(find.textContaining('Não foi possível confirmar'), findsOneWidget);
    expect(t.widget<Switch>(find.byType(Switch).first).value, true);
    g.ignoreWrite = false;
    await t.tap(find.byType(Switch).first);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(find.byType(Switch).first).value, false);
    final write = g.calls.where((x) => x['path'] == '/api/skills/toggle').last;
    expect(write['body'], {
      'name': 'writing/review',
      'enabled': false,
      'profile': 'default',
    });
    expect(g.calls.last['path'], '/api/skills');
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });
  testWidgets(
    '#19 editor preserves failed draft, prevents empty save and confirms entire content',
    (t) async {
      final s = await issueStore();
      final g = SkillsGateway();
      s.gateway = g;
      await t.pumpWidget(
        MaterialApp(
          home: SkillEditor(store: s, skill: g.skills.first),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('/private/'), findsNothing);
      final input = find.byKey(const Key('skill_content'));
      await t.enterText(input, '');
      await t.pump();
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Salvar SKILL.md inteiro'),
            )
            .onPressed,
        isNull,
      );
      const draft = '# Revisão\n\nConteúdo editado completo.';
      await t.enterText(input, draft);
      await t.pump();
      g.rejectWrite = true;
      await t.tap(find.text('Salvar SKILL.md inteiro'));
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar conteúdo completo'));
      await t.pumpAndSettle();
      expect(find.textContaining('rascunho foi preservado'), findsOneWidget);
      expect(t.widget<TextField>(input).controller!.text, draft);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Descartar alterações?'), findsOneWidget);
      await t.tap(find.text('Continuar editando'));
      await t.pumpAndSettle();
      g.rejectWrite = false;
      await t.tap(find.text('Salvar SKILL.md inteiro'));
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar conteúdo completo'));
      await t.pumpAndSettle();
      expect(
        find.text('Conteúdo salvo e conferido no Hermes.'),
        findsOneWidget,
      );
      expect(g.contents['writing/review'], draft);
      await t.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#19 readback failure and profile change keep editor draft without false confirmation',
    (t) async {
      final s = await issueStore();
      final g = SkillsGateway();
      s.gateway = g;
      await t.pumpWidget(
        MaterialApp(
          home: SkillEditor(store: s, skill: g.skills.first),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const Key('skill_content')),
        '# Preserve draft',
      );
      await t.pump();
      g.rejectReadback = true;
      await t.tap(find.text('Salvar SKILL.md inteiro'));
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar conteúdo completo'));
      await t.pumpAndSettle();
      expect(find.textContaining('rascunho foi preservado'), findsOneWidget);
      expect(find.text('Conteúdo salvo e conferido no Hermes.'), findsNothing);
      s.settings = const ConnectionSettings(
        url: 'https://other.example',
        profile: 'work',
      );
      s.invalidateSkills();
      await t.pump();
      expect(
        t.widget<TextField>(find.byKey(const Key('skill_content'))).readOnly,
        true,
      );
      expect(
        t
            .widget<TextField>(find.byKey(const Key('skill_content')))
            .controller!
            .text,
        '# Preserve draft',
      );
      await t.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  testWidgets(
    '#20 #21 only confirmed live steps shimmer; faces are decorative; lifecycle stops tickers',
    (t) async {
      final steps = <Json>[
        {'tool_id': 'done', 'name': 'done', 'complete': true},
        {
          'kind': 'reasoning',
          'output': 'Only real reasoning',
          'complete': true,
        },
        {
          'tool_id': 'live',
          'name': 'active tool',
          'status': 'running',
          'complete': false,
        },
        {
          'tool_id': 'fail',
          'name': 'failed tool',
          'status': 'running',
          'is_error': true,
          'complete': false,
        },
        {
          'tool_id': 'unknown',
          'name': 'unknown tool',
          'status': 'unconfirmed',
          'complete': false,
        },
      ];
      Widget view({bool live = true, bool reduced = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Scaffold(
            body: SingleChildScrollView(
              child: ActivityGroup(activities: steps, streaming: live),
            ),
          ),
        ),
      );
      await t.pumpWidget(view());
      await t.pump();
      await t.tap(find.text('Pensando'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(ThinkingText), findsNWidgets(2));
      final semantics = t.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp(r'.*◔.*')), findsNothing);
      semantics.dispose();
      await t.tap(find.text('Raciocínio'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Only real reasoning'), findsOneWidget);
      steps[2]['exit_code'] = 0;
      await t.pumpWidget(view());
      await t.pump();
      expect(find.byType(ThinkingText), findsOneWidget);
      steps[2].remove('exit_code');
      await t.pumpWidget(view(reduced: true));
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(t.binding.transientCallbackCount, 0);
      await t.pumpWidget(view());
      await t.pump(const Duration(milliseconds: 300));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      expect(t.binding.transientCallbackCount, 0);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(view(live: false));
      await t.pumpAndSettle();
      expect(find.byType(ThinkingText), findsNothing);
      expect(ToolPresentation(steps[4]).active, false);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    '#21 scrolling offscreen, route hiding and disposal stop activity tickers',
    (t) async {
      final scroll = ScrollController();
      Widget view(bool routeEnabled) => MaterialApp(
        home: TickerMode(
          enabled: routeEnabled,
          child: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: const Column(
                children: [
                  ThinkingText(text: 'Active title'),
                  SizedBox(height: 1800),
                  Text('End'),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpWidget(view(true));
      await t.pump(const Duration(milliseconds: 100));
      AnimationController controller() =>
          t
                  .widget<AnimatedBuilder>(
                    find.descendant(
                      of: find.byType(StatusMotion),
                      matching: find.byType(AnimatedBuilder),
                    ),
                  )
                  .animation
              as AnimationController;
      expect(controller().isAnimating, true);
      scroll.jumpTo(1500);
      await t.pump();
      expect(controller().isAnimating, false);
      scroll.jumpTo(0);
      await t.pump();
      expect(controller().isAnimating, true);
      await t.pumpWidget(view(false));
      await t.pump();
      expect(controller().isAnimating, false);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      scroll.dispose();
      expect(t.hasRunningAnimations, false);
    },
  );
  testWidgets(
    '#18 #19 narrow large-text lists, read-only editor, empty and offline recovery',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final s = await issueStore();
      final g = SkillsGateway();
      s.gateway = g;
      g.skills[0]['display_name'] =
          'Uma skill com nome muito longo para conferir a quebra de linha';
      Widget page(Widget child) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: child,
        ),
      );
      final semantics = t.ensureSemantics();
      await t.pumpWidget(page(SkillsScreen(store: s)));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        find.bySemanticsLabel(RegExp('.*Desabilitar.*perfil.*')),
        findsWidgets,
      );
      await t.pumpWidget(page(SkillEditor(store: s, skill: g.skills[2])));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byKey(const Key('skill_content'))).readOnly,
        true,
      );
      expect(find.textContaining('somente leitura'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      g.fail = true;
      await t.pumpWidget(page(SkillsScreen(store: s)));
      await t.pumpAndSettle();
      expect(find.text('Tentar novamente'), findsOneWidget);
      expect(t.takeException(), isNull);
      g.fail = false;
      g.skills = [];
      await t.ensureVisible(find.text('Tentar novamente'));
      await t.pumpAndSettle();
      await t.tap(find.text('Tentar novamente'));
      await t.pumpAndSettle();
      expect(find.textContaining('Nenhuma skill'), findsOneWidget);
      s.connected = false;
      s.invalidateSkills();
      await t.pumpAndSettle();
      expect(find.textContaining('Sem conexão'), findsOneWidget);
      semantics.dispose();
      await t.pumpWidget(const SizedBox());
      s.dispose();
    },
  );
  for (final legacy in [false, true]) {
    test(
      '#20 streaming reasoning preserves phases and history ($legacy)',
      () async {
        HttpOverrides.global = null;
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final f = FixtureServer(legacy: legacy);
        await f.start();
        final s = ChatStore(
          await SharedPreferences.getInstance(),
          allowLocalHttp: true,
        );
        try {
          await s.configure(
            ConnectionSettings(url: f.url, username: 'fixture'),
            'fixture-only',
          );
          await s.newConversation();
          final c = s.active!, ws = f.sockets.single;
          f.event(ws, 'message.start', c.wireId, {});
          f.event(ws, 'reasoning.delta', c.wireId, {'text': 'First '});
          f.event(ws, 'reasoning.delta', c.wireId, {'text': 'reasoning'});
          f.event(ws, 'tool.start', c.wireId, {
            'tool_id': 'one',
            'name': 'terminal',
          });
          f.event(ws, 'tool.start', c.wireId, {
            'tool_id': 'one',
            'name': 'terminal',
          });
          f.event(ws, 'reasoning.delta', c.wireId, {
            'text': 'Second reasoning',
          });
          f.event(ws, 'message.delta', c.wireId, {'text': 'Answer'});
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (c.messages.lastOrNull?.text != 'Answer') {
            if (DateTime.now().isAfter(deadline)) fail('Events not delivered');
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          final a = c.messages.last.activities;
          expect(a, hasLength(3));
          expect(a[0]['output'], 'First reasoning');
          expect(a[0]['complete'], true);
          expect(a[2]['output'], 'Second reasoning');
          expect(a[2]['complete'], true);
          final historical = ChatMessage.fromJson({
            'role': 'assistant',
            'content': 'Answer',
            'reasoning': 'Historical reasoning',
          }, 0);
          expect(
            historical.activities.single['output'],
            'Historical reasoning',
          );
          expect(historical.activities.single['complete'], true);
          expect(
            ChatMessage.fromJson({'content': 'No reasoning'}, 1).activities,
            isEmpty,
          );
        } finally {
          s.dispose();
          await f.close();
        }
      },
    );
  }
}
