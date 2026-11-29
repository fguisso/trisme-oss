// An isolated test double of the documented Hermes 0.22.5 dashboard contract.
// It never calls an LLM or reaches the user's real Hermes account.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class FixtureServer {
  final bool legacy;
  final InternetAddress? bindAddress;
  final String host;
  FixtureServer({
    this.legacy = false,
    this.bindAddress,
    this.host = '127.0.0.1',
  });
  late HttpServer server;
  final List<WebSocket> sockets = [];
  final Map<String, List<Map<String, dynamic>>> histories = {
    'telegram-external': [
      {
        'row_id': 1,
        'role': 'user',
        'content': 'Conversa que começou no Telegram',
      },
      {
        'row_id': 2,
        'role': 'assistant',
        'content': 'Este histórico deve abrir em modo de leitura.',
      },
    ],
  };
  final Map<String, int> sequences = {};
  final Map<String, String> compressionTips = {};
  final Map<String, String> ancestors = {};
  List<Map<String, dynamic>>? searchResults;
  final List<String> methods = [];
  final List<Map<String, dynamic>> configWrites = [];
  final Map<String, String> sessionYolo = {};
  final List<Map<String, dynamic>> steers = [];
  Map<String, dynamic> steerResult = {'status': 'queued'};
  Map<String, dynamic> displayConfig = {};
  bool rejectDisplayRead = false;
  int submissions = 0;
  int connections = 0;
  int transcriptions = 0;
  bool rejectTranscription = false;
  bool disconnectOnSubmit = false;
  bool authRequired = true;
  bool replayDuplicateDelta = false;
  bool holdResponse = false;
  bool suppressToolEvents = false;
  bool rejectResume = false;
  bool emitReady = true;
  String? redirectWsTo;
  int attachmentUploads = 0;
  final List<Map<String, dynamic>> resumeParams = [];
  final Map<String, Map<String, dynamic>> resumeOverrides = {};
  Map<String, dynamic>? lastApproval;
  final Map<String, dynamic> responses = {};
  int _sessions = 0;
  final Set<String> tickets = {};
  final Set<String> admitted = {};
  String get url => 'http://$host:${server.port}';
  Future<void> start() async {
    server = await HttpServer.bind(
      bindAddress ?? InternetAddress.loopbackIPv4,
      0,
    );
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    void reply(Object value, [int status = 200]) {
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(value));
      unawaited(req.response.close());
    }

    if (path == '/api/status') {
      reply({'version': '0.22.5-fixture', 'auth_required': true});
      return;
    }
    if (path == '/api/auth/providers') {
      reply({
        'providers': [
          {'name': 'basic', 'supports_password': true},
        ],
      });
      return;
    }
    if (path == '/auth/password-login') {
      final body = jsonDecode(await utf8.decodeStream(req));
      if (body['username'] != 'fixture' || body['password'] != 'fixture-only') {
        reply({'detail': 'Invalid credentials'}, 401);
        return;
      }
      req.response.cookies.add(
        Cookie('hermes_session_at', 'fixture-session')
          ..httpOnly = true
          ..path = '/',
      );
      reply({'ok': true});
      return;
    }
    if (authRequired &&
        !req.cookies.any(
          (c) => c.name == 'hermes_session_at' && c.value == 'fixture-session',
        )) {
      reply({'detail': 'Authentication required'}, 401);
      return;
    }
    if (path == '/api/auth/ws-ticket') {
      final ticket =
          'one-use-${tickets.length}-${DateTime.now().microsecondsSinceEpoch}';
      tickets.add(ticket);
      reply({'ticket': ticket, 'ttl_seconds': 30});
      return;
    }
    if (path == '/api/config') {
      reply(
        rejectDisplayRead
            ? {'detail': 'Display unavailable'}
            : {'display': displayConfig},
        rejectDisplayRead ? 503 : 200,
      );
      return;
    }
    if (path == '/api/sessions') {
      reply({
        'sessions': [
          for (final entry in histories.entries)
            {
              'id': entry.key,
              'title': entry.key == 'telegram-external'
                  ? 'Planejamento no Telegram'
                  : 'Conversa ${entry.key}',
              'source': entry.key == 'telegram-external' ? 'telegram' : 'gui',
              'message_count': entry.value.length,
            },
        ],
      });
      return;
    }
    if (path == '/api/sessions/search') {
      reply({
        'results':
            searchResults ??
            [
              {
                'session_id': 'telegram-external',
                'title': 'Planejamento no Telegram',
                'source': 'telegram',
              },
            ],
      });
      return;
    }
    if (path.startsWith('/api/sessions/') && path.endsWith('/messages')) {
      final requested = req.uri.pathSegments[2];
      final sid = compressionTips[requested] ?? requested;
      final history =
          [
                if (ancestors[sid] != null) ...?histories[ancestors[sid]],
                ...?histories[sid],
              ]
              .where(
                (m) =>
                    req.uri.queryParameters['include_compacted'] == 'true' ||
                    m['_fixture_compacted'] != true,
              )
              .toList();
      final offset =
          int.tryParse(req.uri.queryParameters['offset'] ?? '0') ?? 0;
      final limit =
          int.tryParse(req.uri.queryParameters['limit'] ?? '100') ?? 100;
      final end = (history.length - offset).clamp(0, history.length);
      final start = (end - limit).clamp(0, end);
      reply({'session_id': sid, 'messages': history.sublist(start, end)});
      return;
    }
    if (path == '/api/audio/transcribe') {
      transcriptions++;
      final body = jsonDecode(await utf8.decodeStream(req));
      final audio = base64Decode((body['data_url'] as String).split(',').last);
      if (body['mime_type'] != 'audio/wav' ||
          audio.length <= 44 ||
          ascii.decode(audio.sublist(0, 4)) != 'RIFF') {
        reply({'detail': 'Invalid WAV'}, 400);
        return;
      }
      if (rejectTranscription) {
        reply({'detail': 'STT provider unavailable'}, 503);
        return;
      }
      reply({
        'ok': true,
        'transcript': 'Esta transcrição veio do servidor de teste.',
        'provider': 'fixture',
      });
      return;
    }
    if (path == '/api/ws') {
      if (redirectWsTo != null) {
        req.response.statusCode = 302;
        req.response.headers.set('Location', redirectWsTo!);
        await req.response.close();
        return;
      }
      if (!tickets.remove(req.uri.queryParameters['ticket'])) {
        reply({'detail': 'Expired ticket'}, 403);
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      connections++;
      sockets.add(ws);
      if (emitReady) {
        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {
                if (!legacy) 'session_authority': true,
                'heartbeat': true,
              },
            },
          }),
        );
      }
      ws.listen(
        (raw) => _rpc(ws, jsonDecode(raw as String)),
        onDone: () => sockets.remove(ws),
      );
      return;
    }
    reply({'detail': 'Not found'}, 404);
  }

  Map<String, dynamic> snapshot(String sid) => {
    'session_id': legacy ? 'runtime-$sid' : sid,
    'stored_session_id': sid,
    'messages': histories[sid] ?? [],
    'running': false,
    'execution_generation': 1,
    'last_sequence': sequences[sid] ?? 0,
    'replay_epoch': 'fixture-epoch',
    'open_requests': [],
    'info': {'model': 'fixture', if (legacy) 'yolo': sessionYolo[sid] == '1'},
  };
  void event(
    WebSocket ws,
    String type,
    String sid,
    Map<String, dynamic> payload, {
    int? seq,
  }) {
    if (ws.readyState != WebSocket.open) return;
    ws.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': sid,
          'seq': seq ?? (sequences[sid] = (sequences[sid] ?? 0) + 1),
          'execution_generation': 1,
          'replay_epoch': 'fixture-epoch',
          'payload': payload,
        },
      }),
    );
  }

  void _rpc(WebSocket ws, Map<String, dynamic> frame) {
    if (frame['method'] == null) {
      responses['${frame['id']}'] = frame['result'];
      return;
    }
    final method = frame['method'] as String;
    methods.add(method);
    final p = Map<String, dynamic>.from(frame['params'] ?? {});
    final wireSid = p['session_id'] as String? ?? '';
    final sid = legacy ? wireSid.replaceFirst('runtime-', '') : wireSid;
    void reply(Object result) => ws.add(
      jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
    );
    switch (method) {
      case 'gateway.capabilities':
        reply({'per_session_exclusive_submit': true});
      case 'client.capabilities':
        reply({
          'server_requests': ['approval'],
        });
      case 'runtime.describe':
        reply({
          'capabilities': ['durable-admission-v1'],
          'session_create': {
            'sources': ['gui'],
            'parameters': ['source', 'request_id', 'client', 'profile'],
          },
        });
      case 'session.create':
        final id = 'mobile-${++_sessions}';
        histories[id] = [];
        reply(snapshot(id));
      case 'session.resume':
        resumeParams.add(p);
        if (rejectResume) {
          ws.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'error': {
                'code': 409,
                'message': 'Session attachment is temporarily unavailable',
              },
            }),
          );
          return;
        }
        reply({
          ...snapshot(compressionTips[sid] ?? sid),
          ...?resumeOverrides[sid],
          if (p['defer_history'] == true) 'messages': [],
        });
      case 'session.activate':
        reply(snapshot(sid));
      case 'prompt.submit':
        if (legacy &&
            (p.containsKey('input_id') || !wireSid.startsWith('runtime-'))) {
          ws.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'error': {
                'code': 4000,
                'message': 'Invalid legacy submit schema or session ID',
              },
            }),
          );
          return;
        }
        final identity = (legacy ? frame['id'] : p['input_id']) as String;
        if (admitted.add(identity)) {
          submissions++;
          histories[sid]!.add({
            'row_id': histories[sid]!.length + 10,
            'role': 'user',
            'content': p['text'],
          });
        }
        if (disconnectOnSubmit) {
          unawaited(ws.close());
          return;
        }
        reply({'accepted': true, 'input_id': identity});
        if (holdResponse) return;
        if (!suppressToolEvents) {
          event(ws, 'tool.start', wireSid, {
            'tool_id': 't1',
            'name': 'consulta_local',
          });
        }
        Timer(const Duration(milliseconds: 150), () {
          if (!suppressToolEvents) {
            event(ws, 'tool.complete', wireSid, {
              'tool_id': 't1',
              'name': 'consulta_local',
            });
          }
          event(ws, 'message.delta', wireSid, {'text': 'Resposta '});
          if (replayDuplicateDelta) {
            event(ws, 'message.delta', wireSid, {
              'text': 'Resposta ',
            }, seq: sequences[wireSid]);
          }
          event(ws, 'message.delta', wireSid, {
            'text': 'confirmada pelo servidor de teste.',
          });
          if (suppressToolEvents) {
            histories[sid]!.addAll([
              {
                'row_id': histories[sid]!.length + 10,
                'role': 'assistant',
                'content': 'Vou conferir.',
                'tool_calls': [
                  {
                    'id': 'quiet-tool',
                    'function': {
                      'name': 'terminal',
                      'arguments': '{"command":"printf QUIET_OK"}',
                    },
                  },
                ],
              },
              {
                'row_id': histories[sid]!.length + 11,
                'role': 'tool',
                'tool_call_id': 'quiet-tool',
                'content': 'QUIET_OK',
              },
            ]);
          }
          const result = 'Resposta confirmada pelo servidor de teste.';
          histories[sid]!.add({
            'row_id': histories[sid]!.length + 10,
            'role': 'assistant',
            'content': result,
          });
          event(ws, 'message.complete', wireSid, {
            'text': result,
            'status': 'complete',
          });
        });
      case 'session.steer':
        steers.add(p);
        reply(steerResult);
      case 'session.interrupt':
        reply({'ok': true});
        event(ws, 'message.complete', wireSid, {'status': 'interrupted'});
      case 'file.attach':
        attachmentUploads++;
        reply({
          'attached': true,
          'ref_text': '@file:fixture.txt',
          'path': '/fixture.txt',
        });
      case 'config.get' when !legacy && p['key'] == 'yolo':
        reply({'scope': 'session', 'value': sessionYolo[sid] ?? '0'});
      case 'config.set':
        configWrites.add(Map<String, dynamic>.from(p));
        if (legacy
            ? !wireSid.startsWith('runtime-') || p['scope'] != 'session'
            : p['key'] != 'yolo' || p.containsKey('scope')) {
          ws.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'error': {'code': 4000, 'message': 'Session scope required'},
            }),
          );
        } else {
          if (p['key'] == 'yolo') {
            sessionYolo[sid] = p['value'] as String;
            if (legacy) {
              event(ws, 'session.info', wireSid, snapshot(sid)['info']);
            }
          }
          reply({'scope': 'session', 'value': p['value']});
        }
      case 'approval.respond':
        lastApproval = p;
        reply({'status': 'resolved'});
      default:
        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'error': {'code': -32601, 'message': 'Unsupported'},
          }),
        );
    }
  }

  Future<void> dropConnections() async {
    for (final ws in List<WebSocket>.of(sockets)) {
      await ws.close();
    }
  }

  Future<void> close() async {
    await dropConnections();
    await server.close(force: true);
  }
}

Uint8List wavFixture() {
  final bytes = Uint8List(44 + 32000);
  final view = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, ascii.encode('RIFF'));
  view.setUint32(4, bytes.length - 8, Endian.little);
  bytes.setRange(8, 16, ascii.encode('WAVEfmt '));
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, 1, Endian.little);
  view.setUint32(24, 16000, Endian.little);
  view.setUint32(28, 32000, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, ascii.encode('data'));
  view.setUint32(40, bytes.length - 44, Endian.little);
  return bytes;
}
