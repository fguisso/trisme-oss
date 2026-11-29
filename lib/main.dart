import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app_state.dart';
import 'field_label.dart';
import 'settings_screen.dart';
import 'message_tile.dart';
import 'clarify_card.dart';
import 'approval_card.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_store.dart';
import 'local_preferences.dart';
import 'models.dart';
import 'voice.dart';
import 'management_screens.dart';
import 'model_effort_sheet.dart';
import 'skill_suggestions.dart';
import 'skills.dart';
import 'session_yolo_tile.dart';
import 'visualize.dart';
import 'composer_suggestions.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Platform.isIOS
      ? ChatStore.withPreferences(await FileLocalPreferences.open())
      : ChatStore(await SharedPreferences.getInstance());
  runApp(HermesApp(store: store));
  unawaited(store.initialize());
}

class HermesApp extends StatelessWidget {
  final ChatStore store;
  const HermesApp({super.key, required this.store});
  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [chatStoreProvider.overrideWithValue(store)],
    child: const HermesRouterApp(),
  );
}

class HermesRouterApp extends ConsumerStatefulWidget {
  const HermesRouterApp({super.key});
  @override
  ConsumerState<HermesRouterApp> createState() => _HermesRouterAppState();
}

class _HermesRouterAppState extends ConsumerState<HermesRouterApp> {
  late final GoRouter router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => ChatScreen(store: ref.read(chatStoreProvider)),
      ),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(path: '/search', builder: (_, _) => const SessionSearchScreen()),
      GoRoute(
        path: '/skills',
        builder: (_, _) => SkillsScreen(store: ref.read(chatStoreProvider)),
      ),
      GoRoute(path: '/crons', builder: (_, _) => const CronsScreen()),
      GoRoute(
        path: '/settings/:section',
        builder: (_, state) =>
            ServiceScreen(section: state.pathParameters['section']!),
      ),
    ],
  );
  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('pt', 'BR'), Locale('en')],
    debugShowCheckedModeBanner: false,
    title: 'Trisme',
    routerConfig: router,
    theme: trismeTheme(Brightness.light),
    darkTheme: trismeTheme(Brightness.dark),
    themeMode: ref.watch(themeModeProvider),
  );
}

ThemeData trismeTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF347FF5),
        brightness: brightness,
      ).copyWith(
        surface: dark ? const Color(0xFF212121) : Colors.white,
        primary: dark ? const Color(0xFF82B1FF) : const Color(0xFF347FF5),
        onSurface: dark ? const Color(0xFFECECEC) : const Color(0xFF202020),
        onSurfaceVariant: dark
            ? const Color(0xFFADADAD)
            : const Color(0xFF737373),
        surfaceContainerLow: dark
            ? const Color(0xFF171717)
            : const Color(0xFFF9F9F9),
        surfaceContainerHighest: dark
            ? const Color(0xFF303030)
            : const Color(0xFFF4F4F4),
        outlineVariant: dark
            ? const Color(0xFF424242)
            : const Color(0xFFE5E5E5),
      );
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide.none,
      ),
    ),
    textTheme: const TextTheme(
      bodyLarge: TextStyle(fontSize: 16, height: 1.55),
      bodyMedium: TextStyle(fontSize: 14, height: 1.45),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: scheme.onSurface,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.onSurface,
        foregroundColor: scheme.surface,
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .4),
      thickness: .5,
    ),
  );
}

enum _QueuedMessageAction { steer, cancel }

class ChatScreen extends ConsumerStatefulWidget {
  final ChatStore store;
  const ChatScreen({super.key, required this.store});
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  ChatStore get store => widget.store;
  VoiceCapture? _voice;
  void _voiceChanged() {
    if (!mounted) return;
    if (_voice?.phase == VoicePhase.done) {
      _closeVoice();
    } else {
      setState(() {});
    }
  }

  void _closeVoice() {
    final capture = _voice;
    _voice = null;
    capture?.removeListener(_voiceChanged);
    // A completion notification may still be dispatching to the bar.
    WidgetsBinding.instance.addPostFrameCallback((_) => capture?.dispose());
    if (mounted) setState(() {});
  }

  Future<void> _startVoice(Conversation c) async {
    if (_voice != null || store.settings == null) return;
    final capture = VoiceCapture(store: store, conversation: c);
    _voice = capture;
    capture.addListener(_voiceChanged);
    setState(() {});
    await capture.start();
  }

  final _draft = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  Conversation? _shownConversation;
  bool _restoreScrollPending = false;
  double _restoreScrollOffset = 0;
  String? _lastDraft;
  bool _preview = false;
  final _composerFocus = FocusNode();
  bool _keyboardWasVisible = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _composerFocus.addListener(() {
      if (mounted) setState(() {});
    });
    ref.listenManual(chatRevisionProvider, (_, _) => _update());
    _update();
    _scroll.addListener(() {
      if (_scroll.hasClients && !_restoreScrollPending) {
        store.setScroll(_scroll.offset);
      }
    });
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardWasVisible && !visible) _composerFocus.unfocus();
    _keyboardWasVisible = visible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(store.save());
    }
    if (state == AppLifecycleState.resumed &&
        store.configured &&
        !store.connected) {
      unawaited(store.connect());
    }
  }

  void _update() {
    if (!mounted) return;
    final c = store.active;
    final changed = !identical(_shownConversation, c);
    if (changed) {
      _composerFocus.unfocus();
      _restoreScrollPending = c != null;
      _restoreScrollOffset = c?.scrollOffset ?? 0;
    }
    final nearBottom =
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent - _scroll.offset < 100;
    if (changed || c?.draft != _lastDraft) {
      _draft.value = TextEditingValue(
        text: c?.draft ?? '',
        selection: TextSelection.collapsed(offset: c?.draft.length ?? 0),
      );
      _lastDraft = c?.draft;
    }
    _shownConversation = c;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(store.active, c)) return;
      final hydrated = c != null && (c.loaded || c.messages.isNotEmpty);
      if (_restoreScrollPending &&
          hydrated &&
          c.messages.isEmpty &&
          !c.hasOlder) {
        _restoreScrollPending = false;
      }
      if (!_scroll.hasClients) return;
      if (_restoreScrollPending && hydrated) {
        final target = _restoreScrollOffset.clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        _scroll.jumpTo(target);
        _restoreScrollPending = false;
        store.setScroll(target);
      } else if (!_restoreScrollPending && nearBottom && c?.running == true) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _voice?.removeListener(_voiceChanged);
    _voice?.dispose();
    WidgetsBinding.instance.removeObserver(this);

    _draft.dispose();
    _scroll.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  Future<void> _connection() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ConnectionSheet(store: store),
  );
  Future<void> _new({String? prompt}) async {
    final previous = store.active;
    await store.newConversation();
    if (!mounted) return;
    if (prompt != null &&
        store.active?.owned == true &&
        !identical(previous, store.active)) {
      store.setDraft(prompt);
    }
    FocusScope.of(context).unfocus();
  }

  Future<void> _loadOlder() async {
    final id = store.active?.id;
    final extent = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    await store.loadOlder();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients && store.active?.id == id) {
        final target = offset + _scroll.position.maxScrollExtent - extent;
        _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
      }
    });
  }

  Future<void> _details() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) {
      final c = store.active!;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(c.title, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 20),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.chat_bubble_outline_rounded),
              title: Text(c.owned ? 'Conversa neste app' : 'Somente leitura'),
              subtitle: Text('Origem: ${c.source}'),
            ),
            if (c.model != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('Modelo desta conversa'),
                subtitle: Text(c.model!),
              ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!store.configured && !_preview) return _onboarding(context);
    final c = store.active;
    final queuedMessages = c?.queuedMessages.toList() ?? const <String>[];
    final showNewChat =
        c != null &&
        (c.messages.isNotEmpty ||
            c.messageCount > 0 ||
            c.hasOlder ||
            c.running ||
            c.unresolvedInput != null);
    return Scaffold(
      key: _scaffold,
      drawer: _drawer(context),
      appBar: AppBar(
        toolbarHeight: 72,
        leadingWidth: 72,
        leading: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Material(
            color: dark ? colors.surfaceContainerHighest : colors.surface,
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: .12),
            shape: const CircleBorder(),
            child: IconButton(
              key: const Key('sessions'),
              tooltip: 'Conversas',
              icon: const Icon(Icons.short_text_rounded, size: 28),
              onPressed: () => _scaffold.currentState!.openDrawer(),
            ),
          ),
        ),
        titleSpacing: 0,
        title: Tooltip(
          message: 'Perfil do Hermes',
          child: TextButton(
            key: const Key('profile_picker'),
            onPressed: store.configured && !store.connecting ? _profiles : null,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              foregroundColor: colors.onSurface,
              disabledForegroundColor: colors.onSurface,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _preview && !store.configured
                        ? 'Prévia offline'
                        : store.settings?.profile ?? 'default',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (store.configured) ...[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 12, 12),
            child: Material(
              color: dark ? colors.surfaceContainerHighest : colors.surface,
              elevation: 2,
              shadowColor: Colors.black.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(28),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showNewChat)
                    IconButton(
                      key: const Key('new_chat'),
                      tooltip: 'Nova conversa',
                      onPressed: store.connected && !store.busy ? _new : null,
                      icon: const Icon(Icons.edit_square, size: 22),
                    ),
                  PopupMenuButton<String>(
                    key: const Key('conversation_menu'),
                    tooltip: 'Mais opções',
                    icon: const Icon(Icons.more_horiz_rounded, size: 24),
                    onSelected: (value) {
                      switch (value) {
                        case 'details':
                          _details();
                        case 'settings':
                          context.push('/settings');
                      }
                    },
                    itemBuilder: (_) => [
                      if (c != null)
                        const PopupMenuItem(
                          value: 'details',
                          child: Text('Sobre esta conversa'),
                        ),
                      const PopupMenuItem(
                        value: 'settings',
                        child: Text('Configurações'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!store.connected && store.configured) _offlineBanner(context),
            if (store.error != null) _errorBanner(context, store.error!),
            if (c != null && !c.owned)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                color: colors.surfaceContainerHighest.withValues(alpha: .55),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline_rounded, size: 17),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Conversa de ${c.source} • somente leitura',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: c == null || (c.messages.isEmpty && !c.hasOlder)
                  ? _empty(context)
                  : _transcript(context, c),
            ),
            for (final approval in store.approvals.where(
              (a) => a.sessionId == c?.id,
            ))
              approval.kind == 'clarify'
                  ? ClarifyCard(
                      key: ValueKey(approval.id),
                      store: store,
                      prompt: approval,
                    )
                  : ApprovalCard(
                      key: ValueKey(approval.id),
                      store: store,
                      approval: approval,
                    ),
            if (c?.unresolvedInput != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    Text(
                      c!.steerInFlight ? 'Enviando ao turno em andamento…' : 'Este envio ainda não foi confirmado. Confira o histórico para evitar duplicação.',
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (!c.steerInFlight)
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: store.connected
                                ? () => store.open(c)
                                : null,
                            child: const Text('Atualizar histórico'),
                          ),
                          TextButton(
                            onPressed: () async {
                              final steer = store.hasUnconfirmedSteer(c);
                              final choice = await showDialog<String>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Liberar um novo envio?'),
                                  content: Text(
                                    steer
                                        ? 'Confira se o Hermes recebeu esta mensagem antes de recolocá-la na fila.\n\n${c.unresolvedText}'
                                        : 'O Hermes pode já ter recebido esta mensagem. Só envie novamente se tiver conferido o histórico.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('Voltar'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, 'acknowledge'),
                                      child: const Text('Já conferi'),
                                    ),
                                    if (steer)
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, 'requeue'),
                                        child: const Text('Voltar à fila'),
                                      ),
                                  ],
                                ),
                              );
                              if (choice != null && store.active == c) {
                                await store.acknowledgeUncertain(
                                  requeueSteer: choice == 'requeue',
                                );
                              }
                            },
                            child: const Text('Já conferi o envio'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            if (c != null && queuedMessages.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: SizedBox(
                  height: 48,
                  child: ListView.separated(
                    shrinkWrap: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: queuedMessages.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) => _queuedMessage(
                      context,
                      c,
                      index,
                      queuedMessages[index],
                    ),
                  ),
                ),
              ),
            // Keep the composer expanded while tapping its controls.
            TextFieldTapRegion(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (c?.owned == true &&
                      _composerFocus.hasFocus &&
                      _voice == null)
                    ComposerSuggestions(
                      key: ValueKey((store.settings?.scope, c!.id)),
                      store: store,
                      controller: _draft,
                      onSelect: (value) {
                        _draft.value = value;
                        _lastDraft = value.text;
                        store.setDraft(value.text);
                      },
                    ),
                  _composer(context, c),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queuedMessage(
    BuildContext context,
    Conversation conversation,
    int index,
    String message,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return UserMessageSurface(
      padding: const EdgeInsetsDirectional.only(start: 16),
      child: Row(
        children: [
          Icon(
            Icons.format_list_bulleted_rounded,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 185),
            child: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          PopupMenuButton<_QueuedMessageAction>(
            tooltip: 'Opções da mensagem na fila',
            icon: Icon(
              Icons.more_horiz_rounded,
              size: 22,
              color: colors.onSurfaceVariant,
            ),
            color: dark ? colors.surfaceContainerHighest : colors.surface,
            surfaceTintColor: Colors.transparent,
            shadowColor: Colors.black.withValues(alpha: .24),
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: colors.outlineVariant),
            ),
            position: PopupMenuPosition.under,
            enabled: !store.hasUnconfirmedSteer(conversation),
            onSelected: (action) async {
              if (action == _QueuedMessageAction.cancel) {
                store.removeQueuedMessage(conversation, index, message);
                return;
              }
              final status = await store.steerQueuedMessage(
                conversation,
                index,
                message,
              );
              if (status != null && mounted && store.active == conversation) {
                ScaffoldMessenger.of(this.context)
                    .showSnackBar(SnackBar(content: Text(status)));
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _QueuedMessageAction.steer,
                enabled: store.canWrite,
                child: const Row(
                  children: [
                    Icon(Icons.subdirectory_arrow_right_rounded, size: 20),
                    SizedBox(width: 12),
                    Flexible(child: Text('Enviar direto')),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _QueuedMessageAction.cancel,
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: colors.error,
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        'Cancelar mensagem',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _onboarding(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: bounds.maxHeight > 56 ? bounds.maxHeight - 56 : 0,
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.air_rounded, size: 30),
                        SizedBox(width: 10),
                        Text(
                          'Trisme',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(flex: 2),
                    Icon(Icons.forum_outlined, size: 52, color: colors.primary),
                    const SizedBox(height: 26),
                    const Text(
                      'Uma conversa.\nO seu Hermes.',
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w600,
                        height: 1.12,
                        letterSpacing: -1.2,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Retome suas conversas, acompanhe o agente e transforme sua voz em texto.',
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.6,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 28),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 19,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Use a rede de casa ou uma VPN que alcance seu servidor. A conexão usa HTTPS.',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.6,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(flex: 3),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const Key('connect'),
                        onPressed: _connection,
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Conectar ao Hermes'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton(
                        key: const Key('preview'),
                        onPressed: () => setState(() => _preview = true),
                        child: const Text('Ver prévia offline'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canStart = store.connected && !store.busy;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Como posso ajudar?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w600,
                letterSpacing: -.7,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 26),
            if (store.configured &&
                (store.active == null || store.active!.owned))
              SkillSuggestions(
                key: ValueKey(
                  'skills-${store.settings?.scope}-${store.active?.id}',
                ),
                store: store,
                start: (prompt) => _new(prompt: prompt),
              )
            else
              Text(
                store.configured
                    ? 'Retome uma conversa pelo menu.'
                    : 'Conecte seu Hermes para começar.',
                style: TextStyle(color: colors.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            if (canStart && store.active == null) ...[
              const SizedBox(height: 14),
              TextButton(
                onPressed: _new,
                child: const Text('Começar conversa'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _offlineBanner(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Row(
      children: [
        const Icon(Icons.cloud_off_outlined, size: 16),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            'Rascunhos salvos neste aparelho',
            style: TextStyle(fontSize: 12),
          ),
        ),
        TextButton(
          onPressed: store.connecting ? null : store.connect,
          child: const Text('Reconectar'),
        ),
      ],
    ),
  );

  Widget _errorBanner(BuildContext context, String message) => Container(
    width: double.infinity,
    color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: .45),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline_rounded, size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
        if (store.needsLogin)
          TextButton(onPressed: _connection, child: const Text('Entrar')),
      ],
    ),
  );

  Widget _transcript(BuildContext context, Conversation c) {
    final messages = presentationMessages(c.messages);
    return ListView.builder(
      key: ValueKey('transcript-${c.id}'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      itemCount: messages.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return c.hasOlder
              ? Center(
                  child: TextButton(
                    onPressed: store.connected && !store.busy && !c.running
                        ? _loadOlder
                        : null,
                    child: const Text(
                      'Carregar mensagens anteriores',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                )
              : const SizedBox.shrink();
        }
        final m = messages[index - 1];
        return MessageTile(
          key: ValueKey('message-${m.id}'),
          message: m,
          model: c.model ?? 'Hermes',
          activityLive:
              store.connected && c.running && (!c.owned || c.attached),
          activitySyncing: !store.connected || (c.owned && !c.attached),
          sendPreview: store.canSendVisualization(c)
              ? (text) => store.sendVisualization(c, text)
              : null,
          loadPreview: (artifact) => loadVisualization(
            artifact,
            gateway: store.active == c && store.connected
                ? store.gateway
                : null,
            directory: c.workingDirectory,
            sessionId: c.historyId,
          ),
        );
      },
    );
  }

  Future<void> _profiles() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text(
              'Perfis',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
          ),
          for (final profile in {store.settings!.profile, ...store.profiles})
            ListTile(
              title: Text(profile),
              trailing: profile == store.settings!.profile
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(ctx, profile),
            ),
        ],
      ),
    );
    if (selected != null && selected != store.settings?.profile) {
      try {
        await store.switchProfile(selected);
      } catch (_) {
        /* Store displays error. */
      }
    }
  }

  Future<void> _models() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ModelEffortSheet(store: store),
  );

  Future<void> _attachments() async {
    final source = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (store.active != null)
              SessionYoloTile(store: store, conversation: store.active!),
            for (final item in [
              (Icons.photo_camera_outlined, 'Câmera', 'camera'),
              (Icons.photo_library_outlined, 'Fotos', 'photos'),
              (Icons.attach_file, 'Arquivos', 'files'),
            ])
              ListTile(
                leading: Icon(item.$1),
                title: Text(item.$2),
                onTap: store.canAttach
                    ? () => Navigator.pop(ctx, item.$3)
                    : null,
              ),
          ],
        ),
      ),
    );
    if (source != null) await store.pickAttachments(source: source);
  }

  Widget _composer(BuildContext context, Conversation? c) {
    if (_voice != null) {
      return VoiceBar(
        capture: _voice!,
        close: () {
          if (_voice != null) _closeVoice();
        },
      );
    }
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final expanded =
        _composerFocus.hasFocus ||
        _draft.text.isNotEmpty ||
        c?.attachments.isNotEmpty == true;
    final controls = _composerControls(context, c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Container(
        decoration: BoxDecoration(
          color: dark ? colors.surfaceContainerHighest : colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            if (!dark)
              BoxShadow(
                color: Colors.black.withValues(alpha: .06),
                blurRadius: 18,
                offset: const Offset(0, 3),
              ),
          ],
        ),
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (store.settings?.unencrypted == true)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  'Conexão sem criptografia',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            if (c?.attachments.isNotEmpty == true)
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final a in c!.attachments)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: InputChip(
                          avatar: Icon(
                            a.image ? Icons.image_outlined : Icons.attach_file,
                            size: 16,
                          ),
                          label: Text(a.name, overflow: TextOverflow.ellipsis),
                          onDeleted: c.unresolvedInput == null
                              ? () => store.removeAttachment(c, a)
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              key: const ValueKey('composer_text_row'),
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!expanded) _attachmentButton(),
                Expanded(
                  key: const ValueKey('composer_field_slot'),
                  child: TextField(
                    key: const Key('composer'),
                    controller: _draft,
                    focusNode: _composerFocus,
                    onTapOutside: (_) => _composerFocus.unfocus(),
                    minLines: expanded ? 3 : 1,
                    maxLines: MediaQuery.viewInsetsOf(context).bottom > 0
                        ? 3
                        : 6,
                    enabled: c?.owned == true,
                    textCapitalization: TextCapitalization.sentences,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.45,
                      color: colors.onSurface,
                    ),
                    decoration: InputDecoration(
                      hintText: c != null && !c.owned
                          ? 'Somente leitura'
                          : 'Pergunte ao Hermes',
                      hintStyle: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w400,
                      ),
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        vertical: 13,
                        horizontal: expanded ? 14 : 0,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: (v) {
                      // Keep the selection already applied by the Android IME.
                      _lastDraft = v;
                      store.setDraft(v);
                      setState(() {});
                    },
                  ),
                ),
                if (!expanded) ...controls,
              ],
            ),
            if (expanded)
              Row(
                children: [
                  _attachmentButton(),
                  IconButton(
                    key: const Key('model_picker'),
                    tooltip: 'Modelo e esforço',
                    onPressed: store.canConfigure && c?.running != true
                        ? _models
                        : null,
                    icon: const Icon(Icons.tune_rounded, size: 23),
                  ),
                  const Spacer(),
                  ...controls,
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _attachmentButton() => IconButton(
    key: const Key('attachment'),
    tooltip: 'Adicionar anexo',
    onPressed: store.canWrite ? _attachments : null,
    icon: const Icon(Icons.add_rounded, size: 26),
  );

  List<Widget> _composerControls(BuildContext context, Conversation? c) => [
    IconButton(
      key: const Key('voice'),
      tooltip: 'Gravar mensagem de voz',
      onPressed: c?.owned == true ? () => _startVoice(c!) : null,
      icon: const Icon(Icons.mic_none_rounded, size: 25),
    ),
    if (c?.running == true && c?.owned == true) ...[
      _composerAction(
        context,
        id: 'stop',
        label: 'Interromper resposta',
        onPressed: store.connected && c!.attached ? store.interrupt : null,
        icon: Icons.stop_rounded,
      ),
      if (_draft.text.isNotEmpty || c!.attachments.isNotEmpty)
        _composerAction(
          context,
          id: 'queue',
          label: c!.attachments.isEmpty
              ? 'Adicionar mensagem à fila'
              : 'A fila aceita apenas texto',
          onPressed: store.canQueue ? store.enqueue : null,
          icon: Icons.playlist_add_rounded,
        ),
    ] else
      _composerAction(
        context,
        id: 'send',
        label: 'Enviar mensagem',
        onPressed:
            store.canWrite &&
                (_draft.text.trim().isNotEmpty ||
                    c?.attachments.isNotEmpty == true)
            ? store.send
            : null,
        icon: Icons.arrow_upward_rounded,
      ),
  ];

  Widget _composerAction(
    BuildContext context, {
    required String id,
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      key: ValueKey(id),
      tooltip: label,
      onPressed: onPressed,
      padding: const EdgeInsets.all(6),
      icon: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: onPressed != null
              ? colors.onSurface
              : colors.onSurface.withValues(alpha: .05),
        ),
        child: Icon(
          icon,
          size: 22,
          color: onPressed != null
              ? colors.surface
              : colors.onSurface.withValues(alpha: .3),
        ),
      ),
    );
  }

  String _lastActive(Conversation c) {
    if (c.lastActive == 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(
      (c.lastActive * 1000).round(),
    ).toLocal();
    return ' • ${date.day}/${date.month}';
  }

  Future<void> _filters() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: store.sourceFilter ?? 'all',
              decoration: const InputDecoration(labelText: 'Origem'),
              items: {'all', ...store.conversations.map((c) => c.source)}
                  .map(
                    (s) => DropdownMenuItem(
                      value: s,
                      child: Text(s == 'all' ? 'Todas as origens' : s),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                store.setFilters(
                  source: value == 'all' ? null : value,
                  archived: store.archivedFilter,
                  onlyRunning: store.runningOnly,
                );
                update(() {});
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: store.archivedFilter,
              decoration: const InputDecoration(
                labelText: 'Conversas arquivadas',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'exclude',
                  child: Text('Ocultar arquivadas'),
                ),
                DropdownMenuItem(
                  value: 'include',
                  child: Text('Incluir arquivadas'),
                ),
                DropdownMenuItem(
                  value: 'only',
                  child: Text('Somente arquivadas'),
                ),
              ],
              onChanged: (value) {
                store.setFilters(
                  source: store.sourceFilter,
                  archived: value!,
                  onlyRunning: store.runningOnly,
                );
                update(() {});
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Somente em execução'),
              value: store.runningOnly,
              onChanged: (value) {
                store.setFilters(
                  source: store.sourceFilter,
                  archived: store.archivedFilter,
                  onlyRunning: value,
                );
                update(() {});
              },
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Concluir'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _drawer(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Drawer(
      width: (MediaQuery.sizeOf(context).width * .88).clamp(0.0, 360.0),
      backgroundColor: colors.surfaceContainerLow,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 12, 12),
              child: Row(
                children: [
                  const Text(
                    'Trisme',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.5,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const Key('search_sessions'),
                    tooltip: 'Buscar conversas',
                    onPressed: () {
                      Navigator.pop(context);
                      context.push('/search');
                    },
                    icon: const Icon(Icons.search_rounded, size: 23),
                  ),
                  IconButton(
                    tooltip: 'Atualizar conversas',
                    onPressed: store.connected ? store.refreshSessions : null,
                    icon: const Icon(Icons.refresh_rounded, size: 21),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              key: const Key('drawer_new_chat'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.edit_square, size: 22),
              minLeadingWidth: 24,
              title: const Text(
                'Nova conversa',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              onTap: store.connected && !store.busy
                  ? () {
                      Navigator.pop(context);
                      _new();
                    }
                  : null,
            ),
            ListTile(
              key: const Key('drawer_skills'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.auto_awesome_outlined, size: 22),
              minLeadingWidth: 24,
              title: const Text(
                'Skills',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              onTap: () {
                Navigator.pop(context);
                context.push('/skills');
              },
            ),
            ListTile(
              key: const Key('drawer_crons'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.schedule_outlined, size: 22),
              minLeadingWidth: 24,
              title: const Text(
                'Crons',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              onTap: () {
                Navigator.pop(context);
                context.push('/crons');
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Conversas recentes',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Filtros',
                    onPressed: _filters,
                    icon: const Icon(Icons.filter_list_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ClipRect(
                key: const Key('drawer_viewport'),
                child: Material(
                  color: colors.surfaceContainerLow,
                  child: store.visibleConversations.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            store.query.isEmpty
                                ? 'Suas conversas vão aparecer aqui.'
                                : 'Nenhuma conversa encontrada.',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          children: [
                            for (final c in store.visibleConversations)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 1,
                                ),
                                child: ListTile(
                                  key: ValueKey('session-${c.id}'),
                                  selected: c.id == store.active?.id,
                                  selectedTileColor:
                                      colors.surfaceContainerHighest,
                                  textColor: colors.onSurface,
                                  selectedColor: colors.onSurface,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 2,
                                  ),
                                  minTileHeight: 52,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  title: Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 15),
                                  ),
                                  subtitle: c.owned
                                      ? null
                                      : Text(
                                          '${c.source} • somente leitura${_lastActive(c)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                  trailing: c.running
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.5,
                                          ),
                                        )
                                      : c.owned
                                      ? null
                                      : Icon(
                                          Icons.lock_outline_rounded,
                                          size: 15,
                                          color: colors.onSurfaceVariant,
                                        ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    store.open(c);
                                  },
                                ),
                              ),
                            if (store.hasMoreSessions && store.connected)
                              TextButton(
                                onPressed: () =>
                                    store.refreshSessions(more: true),
                                child: const Text('Carregar mais'),
                              ),
                          ],
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: ListTile(
                key: const Key('drawer_settings'),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: colors.onSurface,
                  child: Text(
                    'H',
                    style: TextStyle(
                      color: colors.surface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                title: const Text(
                  'Configurações',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
                subtitle: Text(
                  'Perfil ${store.settings?.profile ?? 'local'}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                trailing: const Icon(Icons.more_horiz_rounded, size: 22),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConnectionSheet extends StatefulWidget {
  final ChatStore store;
  const ConnectionSheet({super.key, required this.store});
  @override
  State<ConnectionSheet> createState() => _ConnectionSheetState();
}

class _ConnectionSheetState extends State<ConnectionSheet> {
  late final _url = TextEditingController(
    text: widget.store.settings?.url ?? '',
  );
  late final _username = TextEditingController(
    text: widget.store.settings?.username ?? '',
  );
  late final _profile = TextEditingController(
    text: widget.store.settings?.profile ?? 'default',
  );
  final _password = TextEditingController();
  bool _busy = false;
  bool _waitingForConsent = false;
  bool _showPassword = false;
  String? _error;
  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _profile.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final parsed = Uri.tryParse(_url.text.trim());
      final origin = parsed?.hasAuthority == true && parsed?.scheme == 'http'
          ? parsed!.origin
          : null;
      final uri = ConnectionSettings.validate(
        _url.text,
        allowLocalHttp: widget.store.allowLocalHttp,
        httpConsentOrigin: origin,
      );
      if (origin != null &&
          widget.store.settings?.httpConsentOrigin != origin) {
        setState(() => _waitingForConsent = true);
        final accepted = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Usar conexão sem criptografia?'),
            content: Text(
              'Em $origin, senha, cookies, comandos, conversas e áudio podem trafegar sem criptografia. Prefira HTTPS ou uma VPN confiável; ela pode não proteger todos os trechos.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Usar HTTP neste servidor'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        setState(() => _waitingForConsent = false);
        if (accepted != true) return;
      }
      await widget.store.configure(
        ConnectionSettings(
          url: uri.toString(),
          httpConsentOrigin: origin,
          username: _username.text.trim(),
          profile: _profile.text.trim().isEmpty
              ? 'default'
              : _profile.text.trim(),
        ),
        _password.text,
      );
      _password.clear();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      24,
      24,
      24,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Conectar ao Hermes',
            style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            'Entre com a mesma conta do seu dashboard. A senha não fica salva no app.',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 22),
          FieldLabel(
            label: 'Endereço do servidor',
            child: TextField(
              key: const Key('server_url'),
              controller: _url,
              onChanged: (_) => setState(() {}),
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.link_rounded),
              ),
            ),
          ),
          const SizedBox(height: 14),
          FieldLabel(
            label: 'Usuário',
            child: TextField(
              key: const Key('username'),
              controller: _username,
              autocorrect: false,
              decoration: const InputDecoration(),
            ),
          ),
          const SizedBox(height: 14),
          FieldLabel(
            label: 'Senha',
            child: TextField(
              key: const Key('password'),
              controller: _password,
              obscureText: !_showPassword,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                suffixIcon: IconButton(
                  tooltip: 'Mostrar ou ocultar senha',
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                  icon: Icon(
                    _showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          FieldLabel(
            label: 'Perfil do Hermes',
            child: TextField(
              key: const Key('profile'),
              controller: _profile,
              autocorrect: false,
              decoration: const InputDecoration(),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const Key('save_connection'),
              onPressed: _busy ? null : _save,
              child: _busy && !_waitingForConsent
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Conectar'),
            ),
          ),
          if (widget.store.configured)
            Center(
              child: TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        await widget.store.disconnect();
                        if (context.mounted) Navigator.pop(context);
                      },
                child: const Text('Desconectar e esquecer acesso'),
              ),
            ),
          const SizedBox(height: 14),
          Text(
            Uri.tryParse(_url.text.trim())?.scheme == 'http'
                ? 'Conexão sem criptografia. HTTP exige seu consentimento para este servidor.'
                : 'A conexão usa HTTPS e valida o certificado do servidor. Não há relay, analytics ou push de terceiros.',
            style: TextStyle(fontSize: 11, height: 1.5),
          ),
        ],
      ),
    ),
  );
}
