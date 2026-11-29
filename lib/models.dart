import 'dart:convert';

typedef Json = Map<String, dynamic>;
DateTime? parseTimestamp(dynamic value) {
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      (value * (value.abs() > 100000000000 ? 1 : 1000)).round(),
      isUtc: true,
    ).toLocal();
  }
  return value is String ? DateTime.tryParse(value)?.toLocal() : null;
}

Json object(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : {};

String textContent(dynamic v) {
  if (v is String) return v;
  if (v is List) {
    return v.map((p) => p is String ? p : object(p)['text'] ?? '').join('\n');
  }
  return '';
}

class ConnectionSettings {
  final String url;
  final String username;
  final String profile;
  final String? httpConsentOrigin;
  bool get unencrypted => Uri.tryParse(url)?.scheme == 'http';
  const ConnectionSettings({
    required this.url,
    this.username = '',
    this.profile = 'default',
    this.httpConsentOrigin,
  });
  String get authScope => base64Url.encode(utf8.encode('$url|$username'));
  String get scope => base64Url.encode(utf8.encode('$url|$username|$profile'));
  Json toJson() => {
    'url': url,
    'username': username,
    'profile': profile,
    if (httpConsentOrigin != null) 'httpConsentOrigin': httpConsentOrigin,
  };
  factory ConnectionSettings.fromJson(Json j) => ConnectionSettings(
    url: j['url'] ?? '',
    username: j['username'] ?? '',
    profile: j['profile'] ?? 'default',
    httpConsentOrigin: j['httpConsentOrigin'],
  );
  static Uri validate(
    String raw, {
    bool allowLocalHttp = false,
    String? httpConsentOrigin,
  }) {
    final u = Uri.tryParse(raw.trim());
    if (u == null ||
        !u.hasAuthority ||
        u.host.isEmpty ||
        u.host.contains(RegExp(r'[\s%/@?#\\]')) ||
        u.userInfo.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        !['https', 'http'].contains(u.scheme) ||
        u.port < 1 ||
        u.port > 65535) {
      throw const FormatException(
        'Use HTTP ou HTTPS com host e porta válidos, sem senha, parâmetros ou fragmentos.',
      );
    }
    if (u.scheme == 'http' &&
        httpConsentOrigin != u.origin &&
        !(allowLocalHttp &&
            ['127.0.0.1', 'localhost', '10.0.2.2'].contains(u.host))) {
      throw const FormatException(
        'Confirme o uso de uma conexão HTTP sem criptografia para este servidor.',
      );
    }
    return u.replace(path: u.path.replaceAll(RegExp(r'/+$'), ''));
  }
}

class ChatMessage {
  final String id;
  final String role;
  String text;
  final String? name;
  bool streaming;
  final DateTime? timestamp;
  final List<Json> activities = [];
  final List<Json> toolCalls = [];
  String? toolCallId;
  final Json toolResultMetadata = {};
  DateTime? workStartedAt;
  DateTime? workEndedAt;
  bool workUnconfirmed = false;
  ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.name,
    this.streaming = false,
    this.timestamp,
  });
  factory ChatMessage.fromJson(Json j, int index) {
    final message = ChatMessage(
      id: '${j['row_id'] ?? j['_row_id'] ?? j['id'] ?? index}',
      role: j['role'] ?? 'assistant',
      text: textContent(j['display_content'] ?? j['text'] ?? j['content']),
      name: j['name'] ?? j['tool_name'],
      timestamp: parseTimestamp(j['timestamp']),
    );
    message.toolCallId = j['tool_call_id'];
    for (final key in [
      'is_error',
      'error',
      'exit_code',
      'status',
      'cancelled',
      'duration_s',
      'inline_diff',
    ]) {
      if (j.containsKey(key)) message.toolResultMetadata[key] = j[key];
    }
    final reasoning = textContent(j['reasoning'] ?? j['reasoning_content']);
    if (reasoning.isNotEmpty) {
      message.activities.add({
        'kind': 'reasoning',
        'output': reasoning,
        'complete': true,
      });
    }
    message.workStartedAt = parseTimestamp(j['turn_started_at']);
    message.workEndedAt = parseTimestamp(j['turn_completed_at']);
    for (final raw in j['tool_calls'] as List? ?? []) {
      final call = object(raw);
      final function = object(call['function']);
      message.toolCalls.add({
        'tool_id': call['id'],
        'name': function['name'] ?? call['name'],
        'args': function['arguments'] ?? call['arguments'],
        'complete': false,
      });
    }
    return message;
  }
  Json toJson() => {'id': id, 'role': role, 'text': text, 'name': name};
}

List<ChatMessage> presentationMessages(List<ChatMessage> messages) {
  final result = <ChatMessage>[];
  final turn = <ChatMessage>[];
  void flush() {
    if (turn.isEmpty) return;
    final assistant = turn.where((m) => m.role == 'assistant').lastOrNull;
    final primary = assistant ?? turn.last;
    final grouped =
        ChatMessage(
            id: primary.id,
            role: 'assistant',
            text: assistant?.text ?? '',
            streaming: turn.any((m) => m.streaming),
            timestamp: primary.timestamp,
          )
          ..workStartedAt = turn
              .map((m) => m.workStartedAt)
              .whereType<DateTime>()
              .firstOrNull
          ..workEndedAt = turn
              .map((m) => m.workEndedAt)
              .whereType<DateTime>()
              .lastOrNull
          ..workUnconfirmed = primary.workUnconfirmed;
    for (final m in turn) {
      grouped.activities.addAll(m.activities);
      if (m.role == 'tool') {
        final call = grouped.activities
            .where((a) => a['tool_id'] == m.toolCallId)
            .lastOrNull;
        if (call != null) {
          call.addAll({
            'output': m.text,
            'complete': true,
            ...m.toolResultMetadata,
          });
        } else {
          grouped.activities.add({
            'name': m.name ?? 'Ferramenta',
            'output': m.text,
            'complete': true,
            ...m.toolResultMetadata,
          });
        }
      } else {
        if (m != assistant && m.text.isNotEmpty) {
          grouped.activities.add({
            'kind': 'commentary',
            'text': m.text,
            'complete': true,
          });
        }
        grouped.activities.addAll(m.toolCalls.map((a) => {...a}));
      }
    }
    result.add(grouped);
    turn.clear();
  }

  for (final m in messages) {
    if (m.role == 'user' || m.role == 'system') {
      flush();
      result.add(m);
    } else {
      turn.add(m);
    }
  }
  flush();
  return result;
}

class Conversation {
  final String id;
  String title;
  final String source;
  bool owned;
  bool attached = false;
  int messageCount;
  String? runtimeId;
  String? resolvedId;
  double lastActive = 0;
  bool archived = false;
  String? model;
  String? provider;
  String? effort;
  bool? yolo;
  bool approvalsOff = false;
  // A locally created session has no durable server history before submission.
  bool pendingSession = false;
  bool controlsChosen = false;
  bool modelNeedsConfirmation = false;
  bool get discardable =>
      pendingSession &&
      owned &&
      messageCount == 0 &&
      messages.isEmpty &&
      draft.trim().isEmpty &&
      attachments.isEmpty &&
      queuedMessages.isEmpty &&
      unresolvedInput == null &&
      !running &&
      !controlsChosen;

  DateTime? turnStartedAt;
  int turnRevision = 0;
  String? workingDirectory;
  Set<String> pendingBaseline = {};
  String get wireId => runtimeId ?? resolvedId ?? id;
  String get historyId => resolvedId ?? id;
  List<ChatMessage> messages = [];
  // Raw server rows include hidden projection rows; never persist their content.
  final Set<String> historyRowIds = {};
  List<DraftAttachment> attachments = [];
  String draft = '';
  List<String> queuedMessages = [];
  double scrollOffset = 0;
  bool running = false;
  bool loaded = false;
  bool hasOlder = false;
  int generation = 0;
  int lastSequence = 0;
  String epoch = '';
  String? unresolvedInput;
  String? unresolvedText;
  String? unresolvedDraft;
  String? outboxPhase;
  bool steerInFlight = false;
  Set<String> submittedAttachmentPaths = {};
  Map<String, Json> tools = {};
  Conversation({
    required this.id,
    required this.title,
    this.source = 'gui',
    this.owned = false,
    this.messageCount = 0,
  });
  factory Conversation.fromJson(Json j) {
    final c = Conversation(
      id: '${j['id'] ?? j['session_id']}',
      title: (j['title'] as String?)?.trim().isNotEmpty == true
          ? j['title']
          : 'Conversa sem título',
      source: j['source'] ?? 'desconhecida',
      owned: j['owned'] == true,
      messageCount: (j['message_count'] as num?)?.toInt() ?? 0,
    );
    c.modelNeedsConfirmation = j['model_needs_confirmation'] == true;
    c.controlsChosen = j['controls_chosen'] == true;
    c.pendingSession = j['pending_session'] == true;
    c.effort = j['effort'];
    c.draft = j['draft'] ?? '';
    c.queuedMessages = List<String>.from(j['queued_messages'] ?? []);
    c.attachments = (j['attachments'] as List? ?? [])
        .map((a) => DraftAttachment.fromJson(object(a)))
        .toList();
    c.scrollOffset = (j['scroll_offset'] as num?)?.toDouble() ?? 0;
    c.unresolvedInput = j['unresolved_input'];
    c.unresolvedText = j['unresolved_text'];
    c.unresolvedDraft = j['unresolved_draft'];
    final phase = j['outbox_phase'];
    c.outboxPhase = phase == 'redirecting' ? 'steering' : phase;
    c.submittedAttachmentPaths = Set<String>.from(
      j['submitted_attachment_paths'] ?? [],
    );
    // A crash while staging happened before prompt.submit was attempted.
    if (c.outboxPhase == 'staging') {
      c.unresolvedInput = null;
      c.unresolvedText = null;
      c.unresolvedDraft = null;
      c.outboxPhase = null;
      c.submittedAttachmentPaths.clear();
    }
    // A legacy cache may contain private transcripts: never restore those rows.
    c.messages = [];
    c.loaded = false;
    c.hasOlder = j['has_older'] == true;
    c.resolvedId = j['resolved_id'];
    c.lastActive =
        (j['last_active'] ?? j['last_active_at'] ?? j['started_at'] ?? 0)
            .toDouble();
    c.archived = j['archived'] == true;
    c.running = j['running'] == true;
    c.model = j['model'];
    c.provider = j['provider'];
    c.pendingBaseline = Set<String>.from(j['pending_baseline'] ?? []);
    return c;
  }
  Json toJson() => {
    'id': id,
    'title': title,
    'source': source,
    'owned': owned,
    'message_count': messageCount,
    'has_older': hasOlder,
    'draft': draft,
    if (queuedMessages.isNotEmpty) 'queued_messages': queuedMessages,
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'scroll_offset': scrollOffset,
    'unresolved_input': unresolvedInput,
    'unresolved_text': unresolvedText,
    'unresolved_draft': unresolvedDraft,
    'outbox_phase': outboxPhase,
    'submitted_attachment_paths': submittedAttachmentPaths.toList(),
    'resolved_id': resolvedId,
    'last_active': lastActive,
    'archived': archived,
    'model': model,
    'provider': provider,
    'effort': effort,
    'pending_session': pendingSession,
    'controls_chosen': controlsChosen,
    'model_needs_confirmation': modelNeedsConfirmation,
    'pending_baseline': pendingBaseline.toList(),
  };
}

class DraftAttachment {
  final String path;
  final String name;
  final int size;
  final bool image;
  String? reference;
  bool uploaded = false;
  DraftAttachment({
    required this.path,
    required this.name,
    required this.size,
    required this.image,
  });
  factory DraftAttachment.fromJson(Json j) =>
      DraftAttachment(
          path: j['path'],
          name: j['name'],
          size: j['size'],
          image: j['image'] == true,
        )
        ..reference = j['reference']
        ..uploaded = j['uploaded'] == true;
  Json toJson() => {
    'path': path,
    'name': name,
    'size': size,
    'image': image,
    'reference': reference,
    'uploaded': uploaded,
  };
}

class Approval {
  List<String> get choices => params['choices'] is List
      ? (params['choices'] as List).whereType<String>().toList()
      : const ['once', 'deny'];
  final String id;
  final String sessionId;
  final Json params;
  final bool canonical;
  final String kind;
  Approval(
    this.id,
    this.sessionId,
    this.params, {
    this.canonical = false,
    this.kind = 'approval',
  });
}
