import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'models.dart';
import 'app_version.dart';

class GatewayFailure implements Exception {
  final String message;
  final int? code;
  GatewayFailure(this.message, [this.code]);
  @override
  String toString() => message;
}

// The pinned Dart WebSocket implementation opens its handshake through openUrl.
// Keep redirects disabled on this path as well as on Dio's REST requests.
class _HandshakeClient implements HttpClient {
  final HttpClient inner = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  final Uri origin;
  _HandshakeClient(this.origin);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    // Dart passes implicit ws/wss ports as 0 to a custom handshake client.
    final normalized = url.port == 0
        ? url.replace(port: url.scheme == 'https' ? 443 : 80)
        : url;
    if (normalized.origin != origin.origin) {
      throw const SocketException('Unexpected WebSocket origin');
    }
    final request = await inner.openUrl(method, normalized);
    request.followRedirects = false;
    return request;
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Handshake API: ${invocation.memberName}');
}

class HermesGateway {
  final ConnectionSettings settings;
  final FlutterSecureStorage secrets;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 75),
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );
  final _events = StreamController<Json>.broadcast();
  final Map<String, Completer<Json>> _pending = {};
  final Map<String, Cookie> _cookies = {};
  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSubscription;
  Completer<void>? _ready;
  Future<void>? _disposeFuture;
  _HandshakeClient? _handshakeClient;
  int _nextId = 0;
  bool canonical = false;
  Json runtime = {};
  String? transcriptionProvider;
  bool closed = false;
  final bool allowLocalHttp;
  HermesGateway(
    this.settings, {
    FlutterSecureStorage? secrets,
    this.allowLocalHttp = false,
  }) : secrets = secrets ?? const FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device));
  Stream<Json> get events => _events.stream;
  Uri get base => ConnectionSettings.validate(
    settings.url,
    allowLocalHttp: allowLocalHttp,
    httpConsentOrigin: settings.httpConsentOrigin,
  );
  Uri uri(String path, [Map<String, String> query = const {}]) => base.replace(
    path: '${base.path}$path',
    queryParameters: {'profile': settings.profile, ...query},
  );
  String get _cookieKey => 'hermes.auth.${settings.authScope}';
  String get cookieHeader => _cookies.values
      .where(
        (c) =>
            (!c.secure || base.scheme == 'https') &&
            (c.expires == null || c.expires!.isAfter(DateTime.now().toUtc())),
      )
      .map((c) => '${c.name}=${c.value}')
      .join('; ');

  Future<void> restoreAuth() async {
    final saved =
        await secrets.read(key: _cookieKey) ??
        await secrets.read(key: 'hermes.auth.${settings.scope}');
    if (saved == null) return;
    for (final entry in (jsonDecode(saved) as List)) {
      try {
        final c = Cookie.fromSetCookieValue(entry);
        if (c.expires == null || c.expires!.isAfter(DateTime.now().toUtc())) {
          _cookies[c.name] = c;
        }
      } on FormatException {
        /* Ignore an invalid or expired local cookie. */
      }
    }
  }

  Future<Json> request(
    String method,
    String path, {
    Json? body,
    Map<String, String> query = const {},
  }) async {
    if (closed) throw GatewayFailure('A conexão foi encerrada.');
    try {
      final res = await _dio.requestUri<String>(
        uri(path, query),
        data: body,
        options: Options(
          method: method,
          responseType: ResponseType.plain,
          contentType: Headers.jsonContentType,
          headers: {
            'Accept': 'application/json',
            'Origin': base.origin,
            if (_cookies.isNotEmpty) 'Cookie': cookieHeader,
          },
        ),
      );
      final raw = res.data ?? '';
      if (res.statusCode == 401 ||
          res.statusCode == 403 ||
          (res.statusCode! >= 300 && res.statusCode! < 400)) {
        throw GatewayFailure(
          'Entre novamente no Hermes para continuar.',
          res.statusCode,
        );
      }
      Json data;
      try {
        final decoded = jsonDecode(raw);
        data = decoded is List ? {'items': decoded} : object(decoded);
      } on FormatException {
        data = {};
      }
      if (res.statusCode! >= 400) {
        // Only surface server error text; never include request URLs, cookies or audio.
        final detail = data['detail'];
        throw GatewayFailure(
          detail is String
              ? detail
              : 'O Hermes respondeu com erro ${res.statusCode}.',
          res.statusCode,
        );
      }
      if (data.isEmpty && raw.trim() != '{}') {
        throw GatewayFailure('Resposta incompatível do dashboard.');
      }
      final received = res.headers[HttpHeaders.setCookieHeader] ?? [];
      if (received.isNotEmpty) {
        for (final rawCookie in received) {
          final c = Cookie.fromSetCookieValue(rawCookie);
          if (c.maxAge == 0) {
            _cookies.remove(c.name);
          } else {
            _cookies[c.name] = c;
          }
        }
        await secrets.write(
          key: _cookieKey,
          value: jsonEncode(_cookies.values.map((c) => c.toString()).toList()),
        );
      }
      return data;
    } on DioException catch (e) {
      final cause = '${e.error}'.toLowerCase();
      if (base.scheme == 'http' &&
          (cause.contains('cleartext') ||
              cause.contains('app transport security'))) {
        throw GatewayFailure(
          'O sistema bloqueou a conexão HTTP sem criptografia. Use HTTPS para este servidor.',
        );
      }
      if (kDebugMode) {
        debugPrint(
          'REST failure type: ${e.type}; cause: ${e.error.runtimeType}',
        );
      }
      if (e.type == DioExceptionType.badCertificate ||
          e.error is HandshakeException) {
        throw GatewayFailure(
          'Não foi possível validar o certificado HTTPS do Hermes.',
        );
      }
      if ([
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
      ].contains(e.type)) {
        throw GatewayFailure(
          'O Hermes demorou a responder. Sua gravação e seu rascunho foram preservados. Tente novamente.',
          408,
        );
      }
      throw GatewayFailure('Sem resposta do Hermes. Confira sua conexão.');
    } on TimeoutException {
      throw GatewayFailure('O Hermes demorou a responder. Confira sua rede.');
    } on SocketException {
      throw GatewayFailure('Sem conexão com o Hermes. Confira sua rede.');
    } on HandshakeException {
      throw GatewayFailure(
        'Não foi possível validar o certificado HTTPS do Hermes.',
      );
    }
  }

  Future<void> importSessionCookies(List<String> cookies) async {
    _cookies.clear();
    for (final raw in cookies) {
      final cookie = Cookie.fromSetCookieValue(raw);
      _cookies[cookie.name] = cookie;
    }
    await secrets.write(
      key: _cookieKey,
      value: jsonEncode(_cookies.values.map((c) => c.toString()).toList()),
    );
  }

  Future<void> login(String password) async {
    final providers = await request('GET', '/api/auth/providers');
    final candidates = (providers['providers'] as List? ?? [])
        .map(object)
        .where((p) => p['supports_password'] == true)
        .toList();
    if (candidates.length != 1) {
      throw GatewayFailure(
        'Este dashboard precisa de um método de login ainda não suportado pelo app.',
      );
    }
    await request(
      'POST',
      '/auth/password-login',
      body: {
        'provider': candidates.single['name'],
        'username': settings.username,
        'password': password,
      },
    );
  }

  Future<void> connect() async {
    if (closed) throw GatewayFailure('A conexão foi encerrada.');
    final ticket = await request('POST', '/api/auth/ws-ticket');
    if (ticket['ticket'] is! String) {
      throw GatewayFailure('O dashboard não forneceu um ticket de conexão.');
    }
    final wsUri = uri('/api/ws', {
      'ticket': ticket['ticket'],
    }).replace(scheme: base.scheme == 'https' ? 'wss' : 'ws');
    final ready = Completer<void>();
    try {
      _handshakeClient?.close(force: true);
      _handshakeClient = _HandshakeClient(base);
      final socket = await WebSocket.connect(
        wsUri.toString(),
        headers: {
          'Origin': base.origin,
          if (_cookies.isNotEmpty) HttpHeaders.cookieHeader: cookieHeader,
        },
        customClient: _handshakeClient,
      ).timeout(const Duration(seconds: 15));
      if (closed) {
        await socket.close();
        throw GatewayFailure('A conexão foi encerrada.');
      }
      _socket = socket;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('WebSocket handshake failure type: ${e.runtimeType}');
      }
      throw GatewayFailure(
        'Não foi possível abrir o chat. Confira a conexão e o acesso ao dashboard.',
      );
    }
    _socket!.pingInterval = const Duration(seconds: 20);
    _ready = ready;
    _socketSubscription = _socket!.listen(
      (dynamic raw) {
        if (closed) return;
        try {
          final frame = object(jsonDecode(raw as String));
          if (frame['method'] == 'event') {
            final event = object(frame['params']);
            if (event['type'] == 'gateway.ready') {
              canonical = object(event['payload'])['session_authority'] == true;
              if (!ready.isCompleted) ready.complete();
            }
            _events.add(event);
          } else if (frame.containsKey('method') && frame.containsKey('id')) {
            // Unsupported requests fail immediately so an agent cannot stall waiting for the app.
            if (['approval', 'clarify'].contains(frame['method'])) {
              _events.add({
                'type': '_${frame['method']}',
                'id': frame['id'],
                'payload': object(frame['params']),
              });
            } else {
              _socket?.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'error': {
                    'code': -32601,
                    'message':
                        'This mobile client does not implement this request.',
                  },
                }),
              );
            }
          } else {
            final completer = _pending.remove('${frame['id']}');
            if (completer != null && !completer.isCompleted) {
              if (frame['error'] != null) {
                final e = object(frame['error']);
                completer.completeError(
                  GatewayFailure(
                    e['message'] ?? 'Falha no gateway.',
                    e['code'],
                  ),
                );
              } else {
                completer.complete(object(frame['result']));
              }
            }
          }
        } on FormatException {
          _events.add({'type': '_protocol_error'});
        }
      },
      onError: (Object error) {
        if (!ready.isCompleted) {
          ready.completeError(GatewayFailure('A conexão do chat falhou.'));
        }
      },
      onDone: () {
        _socket = null;
        if (!ready.isCompleted) {
          ready.completeError(
            GatewayFailure('O chat fechou antes de iniciar.'),
          );
        }
        for (final p in _pending.values) {
          if (!p.isCompleted) {
            p.completeError(
              GatewayFailure(
                'Conexão interrompida. O envio pode ter sido recebido.',
              ),
            );
          }
        }
        _pending.clear();
        if (!closed) _events.add({'type': '_disconnected'});
      },
    );
    await ready.future.timeout(const Duration(seconds: 20));
    _ready = null;
    await rpc('client.capabilities', {'server_requests': true});
    runtime = canonical
        ? await rpc('runtime.describe', {})
        : await rpc('gateway.capabilities', {});
  }

  Future<Json> rpc(String method, Json params, {String? requestId}) async {
    if (closed) throw GatewayFailure('A conexão foi encerrada.');
    final ws = _socket;
    if (ws == null) throw GatewayFailure('Chat desconectado.');
    final id = requestId ?? 'mobile-${++_nextId}';
    final c = Completer<Json>();
    _pending[id] = c;
    ws.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    try {
      return await c.future.timeout(const Duration(seconds: 30));
    } finally {
      _pending.remove(id);
    }
  }

  bool get canCreate => !canonical
      ? runtime['per_session_exclusive_submit'] == true
      : (object(runtime['session_create'])['sources'] as List? ?? []).contains(
          'gui',
        );
  Future<Json> create(String requestId, {String? title}) {
    if (!canCreate) {
      throw GatewayFailure(
        'O gateway não anunciou criação de sessões para este app.',
      );
    }
    final supported =
        object(runtime['session_create'])['parameters'] as List? ?? [];
    return rpc('session.create', {
      'source': 'gui',
      'profile': settings.profile,
      if (canonical) 'request_id': requestId else 'idempotency_key': requestId,
      'title': ?title,
      if (supported.contains('client'))
        'client': {'name': 'hermes-droid', 'version': appVersion},
    });
  }

  Future<String> transcribe(String path) async {
    final file = File(path);
    final size = await file.length();
    if (size < 64) {
      throw GatewayFailure('A gravação está vazia. Grave novamente.');
    }
    if (size > 16 * 1024 * 1024) {
      throw GatewayFailure(
        'Gravação muito grande. Use até dois minutos por trecho.',
      );
    }
    final result = await request(
      'POST',
      '/api/audio/transcribe',
      body: {
        'mime_type': 'audio/wav',
        'data_url':
            'data:audio/wav;base64,${base64Encode(await file.readAsBytes())}',
      },
    );
    final text = (result['transcript'] as String? ?? '').trim();
    transcriptionProvider = result['provider'] as String?;
    if (text.isEmpty) {
      throw GatewayFailure(
        'O Hermes não detectou fala. Ouça a gravação e tente novamente.',
      );
    }
    return text;
  }

  Future<void> answer(String id, String choice) async {
    if (closed) throw GatewayFailure('A conexão foi encerrada.');
    _socket?.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'result': {'choice': choice},
      }),
    );
  }

  Future<void> respond(String id, Json result) async {
    if (closed) throw GatewayFailure('A conexão foi encerrada.');
    _socket?.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
  }

  Future<void> dispose({bool forgetAuth = false}) async {
    closed = true;
    final closing = _disposeFuture ??= _closeTransport();
    try {
      if (forgetAuth) await secrets.delete(key: _cookieKey);
    } finally {
      await closing;
    }
  }

  Future<void> _closeTransport() async {
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(GatewayFailure('A conexão foi encerrada.'));
    }
    final socket = _socket;
    _socket = null;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(GatewayFailure('A conexão foi encerrada.'));
      }
    }
    _pending.clear();
    // A WebSocket sink's close future does not mean its input subscription has
    // drained. Detach input before closing the downstream event controller.
    await _socketSubscription?.cancel();
    _socketSubscription = null;
    await socket?.close();
    _handshakeClient?.close(force: true);
    _dio.close(force: true);
    await _events.close();
  }
}
