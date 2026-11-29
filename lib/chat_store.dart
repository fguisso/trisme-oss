import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'gateway.dart';
import 'local_preferences.dart';
import 'models.dart';
import 'visualize_prompt.dart';

class ChatStore extends ChangeNotifier {
  final LocalPreferences prefs;
  HermesGateway? gateway;
  ConnectionSettings? settings;
  final List<Conversation> conversations = [];
  final List<Approval> approvals = [];
  Conversation? active;
  bool connected = false;
  bool connecting = false;
  bool busy = false;
  bool needsLogin = false;
  String? error;
  String query = '';
  final Set<String> _searchHits = {};
  String? version;
  int skillsRevision = 0;
  void invalidateSkills() {
    skillsRevision++;
    notifyListeners();
  }

  bool _unused(Conversation c) {
    if (!c.discardable ||
        prefs.getString('voice.${settings?.scope}.${c.id}') != null) {
      return false;
    }
    final pending = prefs.getString('attachment.pending');
    if (pending != null) {
      try {
        final target = object(jsonDecode(pending));
        if (target['scope'] == settings?.scope && target['id'] == c.id) {
          return false;
        }
      } on FormatException {
        return false; // Preserve metadata while an interrupted picker is uncertain.
      }
    }
    return true;
  }

  void _discardUnused({Conversation? keep}) {
    conversations.removeWhere((c) => c != keep && _unused(c));
  }

  List<String> profiles = ['default'];
  String? sourceFilter;
  String archivedFilter = 'exclude';
  bool runningOnly = false;
  int? totalSessions;
  Timer? _saveTimer;
  Timer? _reconnectTimer;
  Timer? _attachTimer;
  int _attachRetries = 0;
  StreamSubscription<Json>? _subscription;
  int _retry = 0;
  int _selection = 0;
  bool _disposed = false;
  bool hasMoreSessions = true;
  int _remoteOffset = 0;
  final bool allowLocalHttp;
  ChatStore(SharedPreferences prefs, {bool allowLocalHttp = false})
    : this.withPreferences(
        SharedLocalPreferences(prefs),
        allowLocalHttp: allowLocalHttp,
      );
  ChatStore.withPreferences(this.prefs, {this.allowLocalHttp = false});
  bool get configured => settings != null;
  bool get canConfigure =>
      connected &&
      active?.owned == true &&
      active?.attached == true &&
      active?.unresolvedInput == null;
  bool get canWrite => canConfigure && active?.modelNeedsConfirmation != true;
  Iterable<Conversation> get visibleConversations =>
      (conversations
          .where(
            (c) =>
                (!_unused(c) || c == active) &&
                (sourceFilter == null || c.source == sourceFilter) &&
                (archivedFilter == 'include' ||
                    (archivedFilter == 'only' ? c.archived : !c.archived)) &&
                (!runningOnly || c.running) &&
                (c.title.toLowerCase().contains(query.toLowerCase()) ||
                    _searchHits.contains(c.id)),
          )
          .toList()
        ..sort((a, b) => b.lastActive.compareTo(a.lastActive)));

  Future<void> switchProfile(String profile) async {
    final current = settings;
    if (current == null) return;
    await configure(
      ConnectionSettings(
        url: current.url,
        username: current.username,
        profile: profile,
        httpConsentOrigin: current.httpConsentOrigin,
      ),
      '',
    );
  }

  Future<void> setFilters({
    String? source,
    String archived = 'exclude',
    bool onlyRunning = false,
  }) async {
    sourceFilter = source;
    archivedFilter = archived;
    runningOnly = onlyRunning;
    _searchHits.clear();
    notifyListeners();
    try {
      await refreshSessions();
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  bool get canAttach =>
      canWrite && active?.running != true && gateway?.canonical == false;

  Future<void> pickAttachments({String source = 'files'}) async {
    final c = active;
    if (c == null || !canAttach) return;
    try {
      await prefs.setString(
        'attachment.pending',
        jsonEncode({'scope': settings!.scope, 'id': c.id}),
      );
      final paths = <(String, String)>[];
      if (source == 'camera') {
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          requestFullMetadata: false,
        );
        if (photo != null) paths.add((photo.path, photo.name));
      } else if (source == 'photos') {
        for (final photo in await ImagePicker().pickMultiImage(
          requestFullMetadata: false,
        )) {
          paths.add((photo.path, photo.name));
        }
      } else {
        for (final file in await FilePicker.pickFiles()) {
          if (file.path != null) paths.add((file.path!, file.name));
        }
      }
      if (active != c || !canAttach) return;
      await _stageAttachments(c, paths);
    } catch (e) {
      error = '$e';
      notifyListeners();
    } finally {
      await prefs.remove('attachment.pending');
    }
  }

  Future<void> _stageAttachments(
    Conversation c,
    List<(String, String)> paths,
  ) async {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/draft-attachments',
    );
    await dir.create(recursive: true);
    for (final (path, name) in paths) {
      final size = await File(path).length();
      if (size > 16 * 1024 * 1024) {
        throw GatewayFailure('O anexo $name excede 16 MB.');
      }
      final ext = name.split('.').last.toLowerCase();
      final copy = await File(path)
          .copy('${dir.path}/${const Uuid().v4()}.$ext');
      c.attachments.add(
        DraftAttachment(
          path: copy.path,
          name: name,
          size: size,
          image: ['png', 'jpg', 'jpeg', 'webp', 'gif'].contains(ext),
        ),
      );
    }
    _changed();
  }

  Future<void> _recoverAttachments() async {
    final pending = prefs.getString('attachment.pending');
    if (pending == null || !Platform.isAndroid) return;
    try {
      final target = object(jsonDecode(pending));
      final lost = await ImagePicker().retrieveLostData();
      final c = conversations.where((c) => c.id == target['id']).firstOrNull;
      if (target['scope'] == settings?.scope &&
          c?.owned == true &&
          lost.files != null) {
        await _stageAttachments(c!, [
          for (final file in lost.files!) (file.path, file.name),
        ]);
      }
      if (lost.exception != null) {
        error = 'Não foi possível recuperar o anexo. Selecione novamente.';
      }
    } finally {
      await prefs.remove('attachment.pending');
    }
  }

  Future<void> removeAttachment(
    Conversation c,
    DraftAttachment attachment,
  ) async {
    if (c.unresolvedInput != null) return;
    try {
      if (attachment.uploaded && attachment.image && connected) {
        await gateway!.rpc('image.detach', {
          'session_id': c.wireId,
          'path': attachment.reference,
        });
      }
      c.attachments.remove(attachment);
      final file = File(attachment.path);
      if (await file.exists()) await file.delete();
      _changed();
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  Future<List<Json>> modelOptions() async {
    final result = await gateway!.request(
      'GET',
      '/api/model/options',
      query: {'explicit_only': 'true'},
    );
    final usage = await gateway!.request(
      'GET',
      '/api/analytics/models',
      query: {'days': '30'},
    );
    return configuredModelOptions(result, usage);
  }

  static List<Json> configuredModelOptions(Json options, Json usage) {
    final available = <String, Json>{};
    for (final raw in options['providers'] as List? ?? []) {
      final provider = object(raw);
      for (final model in provider['models'] as List? ?? []) {
        if ((provider['unavailable_models'] as List? ?? []).contains(model)) {
          continue;
        }
        available['${provider['slug']}:$model'] = {
          'provider': provider['slug'],
          'provider_name': provider['name'],
          'model': '$model',
        };
      }
    }
    final selected = <String>{
      '${options['provider']}:${options['model']}',
      for (final row in usage['models'] as List? ?? [])
        '${object(row)['provider']}:${object(row)['model']}',
    };
    return [
      for (final id in selected)
        if (available.containsKey(id)) available[id]!,
    ];
  }

  Future<bool> sessionYolo(Conversation c, {bool? value}) async {
    final g = gateway;
    final generation = c.generation;
    final sessionId = c.wireId;
    void check() {
      if (g == null ||
          gateway != g ||
          !connected ||
          !c.owned ||
          !c.attached ||
          active != c ||
          c.wireId != sessionId ||
          c.generation != generation) {
        throw GatewayFailure('Esta sessão não está disponível.');
      }
    }

    check();
    final params = {
      'session_id': sessionId,
      'profile': settings!.profile,
      'key': 'yolo',
    };
    if (value == null && !g!.canonical) {
      if (c.yolo != null) return c.yolo!;
      final live = await g.rpc('session.activate', {
        'session_id': sessionId,
        'profile': g.settings.profile,
        'omit_messages': true,
      });
      check();
      if (live['session_id'] == sessionId) {
        _updateApprovalInfo(c, object(live['info']));
        if (c.yolo != null) return c.yolo!;
      }
    }
    Json result;
    if (value != null) {
      if (c.approvalsOff) {
        throw GatewayFailure(
          'As aprovações estão desativadas no perfil do Hermes.',
        );
      }
      result = await g!.rpc('config.set', {
        ...params,
        if (!g.canonical) 'scope': 'session',
        'value': value ? '1' : '0',
      });
    } else {
      result = await g!.rpc('config.get', params);
    }
    check();
    if (result['scope'] != 'session' || !['0', '1'].contains(result['value'])) {
      throw GatewayFailure('YOLO por sessão não é suportado neste gateway.');
    }
    return result['value'] == '1';
  }

  Future<void> selectEffort(String effort) async {
    final c = active;
    if (c == null || !canConfigure || c.running) {
      throw GatewayFailure('Aguarde a conversa ficar disponível.');
    }
    if (![
      'none',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
      'ultra',
    ].contains(effort)) {
      throw GatewayFailure('Esforço inválido.');
    }
    final g = gateway!;
    final scope = settings!.scope;
    await g.rpc('config.set', {
      'session_id': c.wireId,
      'profile': settings!.profile,
      'key': 'reasoning',
      'value': effort,
      'scope': 'session',
    });
    if (gateway != g || settings?.scope != scope || active != c) return;
    c.effort = effort;
    c.controlsChosen = true;
    _changed();
  }

  Future<bool> selectModel(Json option, {bool confirmed = false}) async {
    final c = active;
    if (c == null || !c.owned || !c.attached || !connected || c.running) {
      return false;
    }
    final safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/@+-]*$');
    if (!safeId.hasMatch('${option['provider']}') ||
        !safeId.hasMatch('${option['model']}')) {
      throw GatewayFailure(
        'O identificador deste modelo não é compatível com a troca por sessão.',
      );
    }
    final g = gateway!;
    final scope = settings!.scope;
    final result = await g.rpc('config.set', {
      'session_id': c.wireId,
      'profile': settings!.profile,
      'key': 'model',
      'value': '${option['model']} --provider ${option['provider']} --session',
      'scope': 'session',
      if (confirmed) 'confirm_expensive_model': true,
    });
    if (gateway != g || settings?.scope != scope || active != c) return true;
    if (result['confirm_required'] == true) return false;
    if (c.modelNeedsConfirmation) error = null;
    c.modelNeedsConfirmation = false;
    c.controlsChosen = true;
    c.model = option['model'];
    c.provider = option['provider'];
    _changed();
    return true;
  }

  void setQuery(String value) {
    query = value;
    _searchHits.clear();
    notifyListeners();
  }

  void appendDraft(Conversation c, String value) {
    c.draft = [c.draft.trim(), value].where((s) => s.isNotEmpty).join('\n');
    _changed();
  }

  Future<void> initialize({bool autoConnect = true}) async {
    final saved = prefs.getString('connection');
    if (saved != null) {
      try {
        settings = ConnectionSettings.fromJson(object(jsonDecode(saved)));
        final cache = prefs.getString('cache.${settings!.scope}');
        if (cache != null) {
          final data = object(jsonDecode(cache));
          conversations.addAll(
            (data['sessions'] as List? ?? []).map(
              (j) => Conversation.fromJson(object(j)),
            ),
          );
          active = conversations
              .where((c) => c.id == data['active'])
              .firstOrNull;
        }
        await _recoverAttachments();
        notifyListeners();
        if (autoConnect) await connect();
      } catch (e) {
        error = '$e';
        notifyListeners();
      }
    }
  }

  Future<void> configure(ConnectionSettings next, String password) async {
    ConnectionSettings.validate(
      next.url,
      allowLocalHttp: allowLocalHttp,
      httpConsentOrigin: next.httpConsentOrigin,
    );
    final candidate = HermesGateway(next, allowLocalHttp: allowLocalHttp);
    await candidate.restoreAuth();
    try {
      if (password.isNotEmpty) await candidate.login(password);
      // Prove authenticated access before replacing the current account/cache.
      await candidate.request('GET', '/api/sessions', query: {'limit': '1'});
    } catch (_) {
      await candidate.dispose();
      rethrow;
    }
    await save();
    _reconnectTimer?.cancel();
    _attachTimer?.cancel();
    await _subscription?.cancel();
    await gateway?.dispose();
    settings = next;
    gateway = candidate;
    conversations.clear();
    approvals.clear();
    active = null;
    final cache = prefs.getString('cache.${next.scope}');
    if (cache != null) {
      final data = object(jsonDecode(cache));
      conversations.addAll(
        (data['sessions'] as List? ?? []).map(
          (j) => Conversation.fromJson(object(j)),
        ),
      );
      active = conversations.where((c) => c.id == data['active']).firstOrNull;
    }
    await prefs.setString('connection', jsonEncode(next.toJson()));
    await connect();
  }

  Future<void> connect() async {
    if (connecting || settings == null || _disposed) return;
    _reconnectTimer?.cancel();
    _attachTimer?.cancel();
    connected = false;
    for (final c in conversations) {
      c.attached = false;
    }
    connecting = true;
    error = null;
    notifyListeners();
    try {
      await _subscription?.cancel();
      await gateway?.dispose();
      final g = HermesGateway(settings!, allowLocalHttp: allowLocalHttp);
      gateway = g;
      await g.restoreAuth();
      final status = await g.request('GET', '/api/status');
      version = status['version'];
      profiles = List<String>.from(status['profiles'] ?? ['default']);
      _subscription = g.events.listen(_onEvent);
      await g.connect();
      connected = true;
      needsLogin = false;
      _retry = 0;
      await refreshSessions();
      // Only sessions this client created are attached for control. Others are REST-only reads.
      if (active != null) await open(active!);
    } catch (e) {
      connected = false;
      error = '$e';
      needsLogin = e is GatewayFailure && [401, 403, 302, 303].contains(e.code);
      if (!needsLogin) _scheduleReconnect();
    } finally {
      connecting = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || needsLogin || settings == null) return;
    _reconnectTimer?.cancel();
    final seconds = [2, 4, 8, 16, 30][_retry.clamp(0, 4)];
    _retry++;
    _reconnectTimer = Timer(Duration(seconds: seconds), connect);
  }

  Future<void> refreshSessions({bool more = false}) async {
    final g = gateway;
    if (g == null) return;
    final remote = await g.request(
      'GET',
      '/api/sessions',
      query: {
        'limit': '50',
        'offset': more ? '$_remoteOffset' : '0',
        'order': 'recent',
        'archived': archivedFilter,
        'source': ?sourceFilter,
      },
    );
    final rows = remote['sessions'] as List? ?? [];
    totalSessions = (remote['total'] as num?)?.toInt();
    _remoteOffset = (more ? _remoteOffset : 0) + rows.length;
    hasMoreSessions = totalSessions != null
        ? _remoteOffset < totalSessions!
        : rows.length == 50;
    for (final row in rows) {
      final fresh = Conversation.fromJson(object(row));
      fresh.owned = false; // Remote metadata never grants local write controls.
      final old = conversations
          .where(
            (c) =>
                c.id == fresh.id ||
                c.resolvedId == fresh.id ||
                c.id == object(row)['_lineage_root_id'],
          )
          .firstOrNull;
      if (old == null) {
        // Empty remote metadata is not a useful recent conversation. Local
        // drafts are retained by the matching branch below. No server deletion.
        if (object(row)['message_count'] == 0) continue;
        conversations.add(fresh);
      } else {
        old.title = fresh.title;
        old.messageCount = fresh.messageCount;
        old.lastActive = fresh.lastActive;
        old.archived = fresh.archived;
        old.resolvedId = fresh.id == old.id ? old.resolvedId : fresh.id;
      }
    }
    if (!g.canonical) {
      try {
        final live = await g.rpc('session.active_list', {
          'profile': settings!.profile,
        });
        for (final raw in live['sessions'] as List? ?? []) {
          final item = object(raw);
          final c = conversations
              .where(
                (c) =>
                    c.historyId == item['session_key'] ||
                    c.wireId == item['id'],
              )
              .firstOrNull;
          if (c != null && (!c.owned || (c != active && !c.attached))) {
            c.running = [
              'working',
              'waiting',
              'starting',
            ].contains(item['status']);
          }
        }
      } on GatewayFailure {
        // Live status is optional; REST data and the current transcript stay usable.
      }
    }
    _changed();
  }

  Future<void> searchRemote(String value) async {
    query = value;
    notifyListeners();
    if (!connected || value.trim().isEmpty) return;
    try {
      final result = await gateway!.request(
        'GET',
        '/api/sessions/search',
        query: {'q': value, 'source': ?sourceFilter},
      );
      if (query != value) return;
      final hits = (result['results'] ?? result['sessions']) as List? ?? [];
      for (final hit in hits) {
        final row = object(hit);
        final c = Conversation.fromJson(row);
        c.owned = false;
        final existing = conversations
            .where(
              (old) =>
                  old.id == c.id ||
                  old.historyId == c.id ||
                  old.id == row['lineage_root'] ||
                  old.id == row['_lineage_root_id'],
            )
            .firstOrNull;
        _searchHits.add(existing?.id ?? c.id);
        if (existing == null) {
          conversations.add(c);
        } else {
          if (row['title'] is String &&
              (row['title'] as String).trim().isNotEmpty) {
            existing.title = c.title;
          }
          if (c.id != existing.id) existing.resolvedId = c.id;
        }
      }
      notifyListeners();
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  Future<void> newConversation({String? title}) async {
    if (!connected || busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final g = gateway!;
      final scope = settings!.scope;
      final snapshot = await g.create(const Uuid().v4(), title: title);
      if (gateway != g || settings?.scope != scope) return;
      await _syncActivityDisplay('${snapshot['session_id']}');
      if (gateway != g || settings?.scope != scope) return;
      final id = '${snapshot['stored_session_id'] ?? snapshot['session_id']}';
      if (id == 'null' || id.isEmpty) {
        throw GatewayFailure(
          'O Hermes não retornou o identificador da conversa.',
        );
      }
      final c =
          Conversation(id: id, title: title ?? 'Nova conversa', owned: true)
            ..pendingSession = true
            ..lastActive = DateTime.now().millisecondsSinceEpoch / 1000;
      _discardUnused();
      conversations.insert(0, c);
      active = c;
      _applySnapshot(c, snapshot);
      await save();
    } catch (e) {
      error = '$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> open(Conversation c, {bool retry = false}) async {
    _attachTimer?.cancel();
    if (!retry) _attachRetries = 0;
    final selection = ++_selection;
    _discardUnused(keep: c);
    active = c;
    if (c.owned) c.attached = false;
    error = null;
    notifyListeners();
    if (!connected) {
      _changed();
      return;
    }
    final transport = gateway!;
    final profile = transport.settings.profile;
    bool current() =>
        !_disposed &&
        connected &&
        gateway == transport &&
        selection == _selection;
    try {
      if (c.owned) {
        var revision = c.turnRevision;
        var snapshot = await transport.rpc('session.resume', {
          'session_id': c.historyId,
          if (transport.canonical)
            'display_projection': true
          else
            'inline_images': false,
          if (!transport.canonical) 'defer_history': true,
          if (!transport.canonical) 'omit_messages': true,
          'profile': profile,
        });
        if (!current()) return;
        if (!transport.canonical && (_snapshotRunning(snapshot) || c.running)) {
          // Inflight snapshots must stay coherent with streaming events.
          revision = c.turnRevision;
          snapshot = await transport.rpc('session.resume', {
            'session_id':
                snapshot['stored_session_id'] ??
                snapshot['resumed'] ??
                c.historyId,
            'inline_images': false,
            'profile': profile,
          });
          if (!current()) return;
          if (revision != c.turnRevision &&
              c.running != _snapshotRunning(snapshot)) {
            return await open(c, retry: true);
          }
          _applySnapshot(c, snapshot);
        } else if (!transport.canonical) {
          final historyId =
              snapshot['stored_session_id'] ??
              object(snapshot['info'])['stored_session_id'] ??
              snapshot['resumed'] ??
              c.historyId;
          final history = await transport.request(
            'GET',
            '/api/sessions/${Uri.encodeComponent(historyId)}/messages',
            query: {
              'limit': '100',
              'order': 'latest',
              'inline_images': 'false',
              'include_compacted': 'true',
            },
          );
          if (!current()) return;
          if (revision != c.turnRevision) return await open(c, retry: true);
          _applySnapshot(
            c,
            snapshot,
            historyRows: history['messages'] as List? ?? [],
          );
          _resolveHistoryPage(c, history);
        } else {
          if (revision != c.turnRevision &&
              c.running != _snapshotRunning(snapshot)) {
            return await open(c, retry: true);
          }
          _applySnapshot(c, snapshot);
        }
        await _syncActivityDisplay(c.wireId);
        if (!current()) return;
      } else {
        final history = await transport.request(
          'GET',
          '/api/sessions/${Uri.encodeComponent(c.historyId)}/messages',
          query: {
            'limit': '100',
            'order': 'latest',
            'inline_images': 'false',
            'include_compacted': 'true',
          },
        );
        if (!current()) return;
        final rows = history['messages'] as List? ?? [];
        _mergeLatestPage(c, rows);
        _resolveHistoryPage(c, history);
      }
    } catch (e) {
      if (!current()) return;
      if (c.pendingSession &&
          c.messages.isEmpty &&
          c.messageCount == 0 &&
          c.unresolvedInput == null &&
          e is GatewayFailure &&
          e.message.toLowerCase().contains('session not found')) {
        try {
          await _restoreUnsubmitted(c);
          _changed();
          return;
        } catch (restoreError) {
          c.attached = false;
          if (selection == _selection) error = '$restoreError';
          _changed();
          return;
        }
      }
      if (c.pendingSession) c.attached = false;
      if (selection == _selection) error = '$e';
      if (c.owned && connected && selection == _selection && !_disposed) {
        final delay = [2, 4, 8, 16, 30][_attachRetries.clamp(0, 4)];
        _attachRetries++;
        _attachTimer = Timer(Duration(seconds: delay), () {
          if (!_disposed && connected && active?.id == c.id) {
            unawaited(open(c, retry: true));
          }
        });
      }
    }
    _changed();
    _drainQueue(c);
  }

  Future<void> _restoreUnsubmitted(Conversation c) async {
    final g = gateway!;
    final scope = settings!.scope;
    final snapshot = await g.create(const Uuid().v4(), title: c.title);
    if (gateway != g || settings?.scope != scope) return;
    final model = c.model, provider = c.provider, effort = c.effort;
    _applySnapshot(c, snapshot);
    c.resolvedId = snapshot['stored_session_id'] ?? snapshot['session_id'];
    c.model = model ?? c.model;
    c.provider = provider ?? c.provider;
    c.effort = effort ?? c.effort;
    c.attached = false;
    await _syncActivityDisplay(c.wireId);
    if (model != null && provider != null) {
      final result = await g.rpc('config.set', {
        'session_id': c.wireId,
        'profile': g.settings.profile,
        'key': 'model',
        'value': '$model --provider $provider --session',
        'scope': 'session',
      });
      c.modelNeedsConfirmation = result['confirm_required'] == true;
      if (c.modelNeedsConfirmation) {
        error =
            'Confirme novamente o modelo em Modelo e esforço antes de enviar.';
      }
    }
    if (effort != null) {
      await g.rpc('config.set', {
        'session_id': c.wireId,
        'profile': g.settings.profile,
        'key': 'reasoning',
        'value': effort,
        'scope': 'session',
      });
    }
    c.attached = true;
  }

  Future<void> _syncActivityDisplay(String runtimeId) async {
    final g = gateway;
    if (g == null || g.canonical || runtimeId.isEmpty || runtimeId == 'null') {
      return;
    }
    Json config;
    try {
      config = await g.request('GET', '/api/config');
    } on GatewayFailure catch (e) {
      if (e.code == 404 || e.code == 405) {
        return; // Older compatible dashboards.
      }
      rethrow;
    }
    if (_disposed || gateway != g || g.closed) return;
    final display = object(config['display']);
    // Legacy runtimes snapshot these flags when created. Bring an old runtime
    // in line with the operator's enabled profile preference on every attach.
    // These setters ALSO persist that same preference in this Hermes version.
    final mode = display['tool_progress'];
    for (final entry in <String, String>{
      if (['new', 'all', 'verbose'].contains(mode)) 'verbose': '$mode',
      if (display['show_reasoning'] == true) 'reasoning': 'show',
    }.entries) {
      await g.rpc('config.set', {
        'session_id': runtimeId,
        'profile': g.settings.profile,
        'scope': 'session',
        'key': entry.key,
        'value': entry.value,
      });
    }
  }

  void _applyMessages(Conversation c, List rows, {bool hasMore = false}) {
    c.hasOlder = hasMore;
    c.historyRowIds
      ..clear()
      ..addAll(_rowIds(rows));
    c.messages = [
      for (final (i, row) in rows.indexed)
        if (object(row)['display_kind'] != 'hidden')
          ChatMessage.fromJson(object(row), i),
    ];
    c.loaded = true;
  }

  void _mergeLatestPage(Conversation c, List rows) {
    if (!c.loaded || rows.length < 100) {
      _applyMessages(c, rows, hasMore: rows.length == 100);
      return;
    }
    final latest = [
      for (final (i, row) in rows.indexed)
        if (object(row)['display_kind'] != 'hidden')
          ChatMessage.fromJson(object(row), i),
    ];
    final newIds = latest.map((m) => m.id).toSet();
    final overlap = c.messages.indexWhere((m) => newIds.contains(m.id));
    if (overlap < 0) {
      // A remote window without overlap cannot safely be spliced into the cached history.
      _applyMessages(c, rows, hasMore: true);
      c.scrollOffset = 0;
    } else {
      c.messages = [...c.messages.take(overlap), ...latest];
      c.historyRowIds.addAll(_rowIds(rows));
    }
  }

  Iterable<String> _rowIds(List rows) => rows.indexed.map(
    (entry) => ChatMessage.fromJson(object(entry.$2), entry.$1).id,
  );

  void _resolveHistoryPage(Conversation c, Json page) {
    final id = page['session_id'];
    if (id is String && id.isNotEmpty) c.resolvedId = id;
  }

  bool _snapshotRunning(Json snapshot) =>
      (snapshot['running'] ?? object(snapshot['info'])['running']) == true;

  ChatMessage _workingMessage(Conversation c) {
    final last = c.messages.lastOrNull;
    if (last != null && last.role == 'assistant' && last.streaming) return last;
    final message = ChatMessage(
      id: const Uuid().v4(),
      role: 'assistant',
      text: '',
      streaming: true,
      timestamp: DateTime.now(),
    )..workStartedAt = c.turnStartedAt ??= DateTime.now();
    c.messages.add(message);
    return message;
  }

  void _applySnapshot(Conversation c, Json snapshot, {List? historyRows}) {
    if (snapshot['session_id'] is! String ||
        (snapshot['session_id'] as String).isEmpty) {
      throw GatewayFailure(
        'O Hermes não confirmou o vínculo com esta conversa. Reconectando…',
      );
    }
    final info = object(snapshot['info']);
    final previousId = c.runtimeId;
    final previousWork = c.messages.lastOrNull;
    final previousUser = c.messages.where((m) => m.role == 'user').lastOrNull;
    final startedAt = c.turnStartedAt;
    final generation = (snapshot['execution_generation'] as num?)?.toInt();
    final running = _snapshotRunning(snapshot);
    if (c.runtimeId != snapshot['session_id']) {
      c.yolo = null;
      c.approvalsOff = false;
    }
    c.attached = true;
    approvals.removeWhere((a) => a.sessionId == c.id);
    c.runtimeId = snapshot['session_id'];
    _updateApprovalInfo(c, info);
    c.resolvedId =
        snapshot['stored_session_id'] ??
        object(snapshot['info'])['stored_session_id'] ??
        snapshot['resumed'] ??
        c.resolvedId;
    c.model = object(snapshot['info'])['model'] ?? c.model;
    c.provider = object(snapshot['info'])['provider'] ?? c.provider;
    c.effort = object(snapshot['info'])['reasoning_effort'] ?? c.effort;
    if ((info['cwd'] ?? snapshot['cwd']) case final String directory) {
      c.workingDirectory = directory;
    }
    if (historyRows != null) {
      _mergeLatestPage(c, historyRows);
    } else {
      _applyMessages(
        c,
        (snapshot['display_messages'] ?? snapshot['messages']) as List? ?? [],
      );
    }
    c.running = running;
    c.lastSequence = (snapshot['last_sequence'] as num?)?.toInt() ?? 0;
    c.epoch = '${snapshot['replay_epoch'] ?? ''}';
    final inflight = object(snapshot['inflight']);
    final user = textContent(inflight['user']);
    final assistant = textContent(inflight['assistant']);
    final latestUser = c.messages.where((m) => m.role == 'user').lastOrNull;
    final sameTurn =
        previousWork?.streaming == true &&
        (generation == null || generation == c.generation) &&
        (user.isNotEmpty
            ? user.trim() == previousUser?.text.trim()
            : previousId == c.runtimeId &&
                  (latestUser == null ||
                      latestUser.text == previousUser?.text));
    c.generation = generation ?? c.generation;
    if (!sameTurn || !running) c.tools.clear();
    c.turnStartedAt = running
        ? parseTimestamp(
                snapshot['turn_started_at'] ?? info['turn_started_at'],
              ) ??
              (sameTurn ? startedAt : null) ??
              DateTime.now()
        : null;
    if (user.isNotEmpty && latestUser?.text.trim() != user.trim()) {
      c.messages.add(
        ChatMessage(id: 'inflight-user', role: 'user', text: user),
      );
    }
    if (!running &&
        assistant.isNotEmpty &&
        c.messages.lastOrNull?.text != assistant) {
      c.messages.add(
        ChatMessage(
          id: 'inflight-assistant',
          role: 'assistant',
          text: assistant,
        ),
      );
    }
    if (c.unresolvedInput != null &&
        c.outboxPhase != 'staging' &&
        !hasUnconfirmedSteer(c)) {
      final matches = c.messages
          .where(
            (m) =>
                m.role == 'user' &&
                m.text.trim() == c.unresolvedText?.trim() &&
                !c.pendingBaseline.contains(m.id),
          )
          .toList();
      final queued = (snapshot['pending'] as List? ?? []).any(
        (p) => object(p)['input_id'] == c.unresolvedInput,
      );
      final inFlightMatches =
          inflight['user'] is String &&
          (inflight['user'] as String).trim() == c.unresolvedText?.trim();
      if (matches.length == 1 || queued || inFlightMatches) {
        _acceptedSubmission(c);
      }
    }
    if (running) {
      if (sameTurn &&
          latestUser == null &&
          user.isEmpty &&
          previousUser != null) {
        c.messages.add(previousUser);
      }
      if (sameTurn) c.messages.add(previousWork!);
      final work = _workingMessage(c);
      work.workStartedAt = c.turnStartedAt;
      if (assistant.isNotEmpty && !work.text.startsWith(assistant)) {
        work.text = assistant;
      }
    } else if (sameTurn &&
        latestUser != null &&
        identical(c.messages.lastOrNull, latestUser)) {
      c.messages.add(
        previousWork!
          ..streaming = false
          ..workUnconfirmed = true
          ..workEndedAt = DateTime.now(),
      );
    }
    for (final entry in snapshot['open_requests'] as List? ?? []) {
      final frame = object(entry);
      if (['approval', 'clarify'].contains(frame['method'])) {
        _onEvent({
          'type': '_${frame['method']}',
          'id': frame['id'],
          'session_id': c.wireId,
          'payload': frame['params'],
        });
      }
    }
    for (final entry in snapshot['prompts'] as List? ?? []) {
      final prompt = object(entry);
      if (['approval', 'clarify'].contains(prompt['kind'])) {
        _onEvent({
          'type': '${prompt['kind']}.request',
          'session_id': c.wireId,
          'execution_generation': c.generation,
          'payload': prompt,
        });
      }
    }
  }

  Future<void> loadOlder() async {
    final c = active;
    if (c == null || !connected || busy) return;
    busy = true;
    notifyListeners();
    try {
      final page = await gateway!.request(
        'GET',
        '/api/sessions/${Uri.encodeComponent(c.historyId)}/messages',
        query: {
          'limit': '100',
          'offset': '${c.historyRowIds.length}',
          'order': 'latest',
          'inline_images': 'false',
          'include_compacted': 'true',
        },
      );
      final rows = page['messages'] as List? ?? [];
      c.hasOlder = rows.length == 100;
      c.historyRowIds.addAll(_rowIds(rows));
      _resolveHistoryPage(c, page);
      final existing = c.messages.map((m) => m.id).toSet();
      c.messages.insertAll(0, [
        for (final (i, row) in rows.indexed)
          if (object(row)['display_kind'] != 'hidden' &&
              !existing.contains(ChatMessage.fromJson(object(row), i).id))
            ChatMessage.fromJson(object(row), i),
      ]);
      if (rows.isEmpty) error = 'Você chegou ao início da conversa.';
    } catch (e) {
      error = '$e';
    }
    busy = false;
    _changed();
  }

  void setDraft(String text) {
    active?.draft = text;
    _changed();
  }

  void setScroll(double offset) {
    active?.scrollOffset = offset;
    _queueSave();
  }

  void _queueSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), save);
  }

  void _changed() {
    _queueSave();
    if (!_disposed) notifyListeners();
  }

  Future<void> save() async {
    _saveTimer?.cancel();
    if (settings == null) return;
    await prefs.setString(
      'cache.${settings!.scope}',
      jsonEncode({
        'active': active?.id,
        'sessions': conversations
            .where((c) => !_unused(c))
            .map((c) => c.toJson())
            .toList(),
      }),
    );
  }

  bool get canQueue =>
      canWrite &&
      active!.attachments.isEmpty &&
      active!.draft.trim().isNotEmpty;

  void enqueue() {
    final c = active;
    if (c == null || !canQueue) return;
    c.queuedMessages.add(c.draft.trim());
    c.draft = '';
    _changed();
    _drainQueue(c);
  }

  void removeQueuedMessage(Conversation c, int index, String expected) {
    if (active != c ||
        hasUnconfirmedSteer(c) ||
        index >= c.queuedMessages.length ||
        c.queuedMessages[index] != expected) {
      return;
    }
    c.queuedMessages.removeAt(index);
    _changed();
  }

  bool hasUnconfirmedSteer(Conversation c) => c.outboxPhase == 'steering';

  Future<String?> steerQueuedMessage(
    Conversation c,
    int index,
    String expected,
  ) async {
    if (active != c ||
        !canWrite ||
        index >= c.queuedMessages.length ||
        c.queuedMessages[index] != expected) {
      return null;
    }
    final g = gateway!;
    final sessionId = c.wireId;
    final generation = c.generation;
    final id = const Uuid().v4();
    final text = c.queuedMessages.removeAt(index);
    c.unresolvedInput = id;
    c.unresolvedText = text;
    c.outboxPhase = 'steering';
    c.steerInFlight = true;
    error = null;
    _changed();

    void keepQueued() {
      c.queuedMessages.insert(c.running ? index : 0, text);
      _clearSubmission(c);
      _changed();
      _drainQueue(c);
    }

    try {
      await save();
      if (_disposed || gateway != g || c.unresolvedInput != id) return null;
      if (!connected ||
          !c.attached ||
          c.wireId != sessionId ||
          !c.running ||
          c.generation != generation) {
        keepQueued();
        return null;
      }
      final result = await g.rpc('session.steer', {
        'session_id': sessionId,
        'profile': g.settings.profile,
        'text': prepareVisualizePrompt(text),
        if (g.canonical) 'execution_generation': generation,
      });
      if (_disposed || gateway != g || c.unresolvedInput != id) return null;
      final status = result['status'];
      if (status == 'queued') {
        _clearSubmission(c);
        _changed();
        _drainQueue(c);
        return 'O Hermes recebeu a instrução.';
      }
      if (status == 'rejected' && result['delivered'] == false) {
        keepQueued();
        return c.running
            ? 'O turno não recebeu a mensagem. Ela ficou na fila.'
            : null;
      }
    } on GatewayFailure catch (e) {
      if (_disposed || gateway != g || c.unresolvedInput != id) return null;
      if ([-32601, 4001, 4010].contains(e.code)) {
        keepQueued();
        return c.running
            ? 'Este turno não aceita o envio imediato. A mensagem ficou na fila.'
            : null;
      }
    } catch (_) {
      if (_disposed || gateway != g || c.unresolvedInput != id) return null;
    } finally {
      c.steerInFlight = false;
      if (!_disposed) _changed();
    }

    error = 'O envio ao turno atual ficou sem confirmação.';
    _changed();
    return null;
  }

  void _drainQueue(Conversation c) {
    if (!_disposed &&
        connected &&
        conversations.contains(c) &&
        c.owned &&
        c.attached &&
        !c.running &&
        !c.modelNeedsConfirmation &&
        c.unresolvedInput == null &&
        c.queuedMessages.isNotEmpty) {
      unawaited(_submit(c, queued: true));
    }
  }

  Future<void> send() async {
    final c = active;
    if (c == null || !canWrite || c.running) return;
    if (c.queuedMessages.isNotEmpty) {
      _drainQueue(c);
      return;
    }
    if (c.draft.trim().isEmpty && c.attachments.isEmpty) return;
    await _submit(c);
  }

  bool canSendVisualization(Conversation c) =>
      !_disposed &&
      identical(active, c) &&
      canWrite &&
      gateway != null &&
      !c.running &&
      c.queuedMessages.isEmpty;

  Future<void> sendVisualization(Conversation c, String text) async {
    if (!canSendVisualization(c) || text.trim().isEmpty) return;
    await _submit(c, visualization: text);
  }

  Future<void> _submit(
    Conversation c, {
    bool queued = false,
    String? visualization,
  }) async {
    final g = gateway!;
    final usesDraft = !queued && visualization == null;
    final originalDraft =
        visualization ??
        (queued ? c.queuedMessages.removeAt(0) : c.draft.trim());
    final attachments = usesDraft
        ? List.of(c.attachments)
        : <DraftAttachment>[];
    final id = const Uuid().v4();
    // Reserve synchronously before the first await, including attachment staging.
    c.unresolvedInput = id;
    c.unresolvedDraft = usesDraft ? originalDraft : null;
    c.outboxPhase = usesDraft
        ? 'staging'
        : queued
        ? 'queued'
        : 'visualize';
    c.submittedAttachmentPaths = attachments.map((a) => a.path).toSet();
    if (usesDraft) {
      notifyListeners();
      await save();
    }
    // Upload only after the explicit Send action; retain staged references on errors.
    try {
      for (final a in attachments.where((a) => !a.uploaded)) {
        final bytes = await File(a.path).readAsBytes();
        final result = await g.rpc(
          a.image ? 'image.attach_bytes' : 'file.attach',
          a.image
              ? {
                  'session_id': c.wireId,
                  'content_base64': base64Encode(bytes),
                  'filename': a.name,
                }
              : {
                  'session_id': c.wireId,
                  'name': a.name,
                  'data_url':
                      'data:application/octet-stream;base64,${base64Encode(bytes)}',
                },
        );
        a.reference =
            '${result[a.image ? 'path' : 'ref_text'] ?? result['ref_path'] ?? ''}';
        a.uploaded = true;
        await save();
      }
    } catch (e) {
      _clearSubmission(c);
      error = 'Não foi possível preparar os anexos. $e';
      _changed();
      return;
    }
    final text = [
      visualization == null
          ? prepareVisualizePrompt(originalDraft)
          : originalDraft,
      if (originalDraft.isEmpty && attachments.any((a) => a.image))
        '[Imagem anexada]',
      ...attachments.where((a) => !a.image).map((a) => a.reference ?? ''),
    ].where((s) => s.isNotEmpty).join('\n');
    c.unresolvedText = text;
    c.pendingSession = false;
    if (usesDraft) c.outboxPhase = 'submitting';
    c.pendingBaseline = c.messages
        .where((m) => m.role == 'user')
        .map((m) => m.id)
        .toSet();
    c.running = true;
    c.turnRevision++;
    c.turnStartedAt = DateTime.now();
    c.lastActive = DateTime.now().millisecondsSinceEpoch / 1000;
    c.messages.add(
      ChatMessage(
        id: id,
        role: 'user',
        text: text.isEmpty ? attachments.map((a) => a.name).join(', ') : text,
        timestamp: DateTime.now(),
      ),
    );
    _workingMessage(c);
    error = null;
    final sessionId = c.wireId;
    await save(); // Persist identity BEFORE attempting a network send.
    if (_disposed) return;
    notifyListeners();
    try {
      if (gateway != g || !connected || !c.attached || c.wireId != sessionId) {
        throw GatewayFailure('A conexão mudou antes do envio.');
      }
      final receipt = await g.rpc('prompt.submit', {
        'session_id': sessionId,
        'text': text,
        if (g.canonical) 'input_id': id,
        // The legacy gateway may still be settling the previous turn.
        if (!g.canonical && queued) 'queued': true,
        'profile': g.settings.profile,
      }, requestId: id);
      if (gateway != g || c.unresolvedInput != id) return;
      if (receipt['execution_generation'] is num) {
        c.generation = (receipt['execution_generation'] as num).toInt();
      }
      _acceptedSubmission(c);
      if (c.title == 'Nova conversa') {
        final title = displayVisualizePrompt(text);
        c.title = title.length > 48 ? '${title.substring(0, 48)}…' : title;
      }
    } catch (e) {
      if (gateway != g || c.unresolvedInput != id) return;
      if (e is GatewayFailure && e.code != null && c.running) {
        c.running = false;
        final work = c.messages.lastOrNull;
        if (work?.streaming == true) {
          work!
            ..streaming = false
            ..workUnconfirmed = true
            ..workEndedAt = DateTime.now();
        }
        c.turnStartedAt = null;
      } else if (connected && identical(active, c)) {
        unawaited(open(c));
      }
      error =
          'Envio sem confirmação. Confira o histórico antes de tentar novamente. $e';
    }
    _changed();
    _drainQueue(c);
  }

  void _clearSubmission(Conversation c) {
    c.unresolvedInput = null;
    c.unresolvedText = null;
    c.unresolvedDraft = null;
    c.outboxPhase = null;
    c.submittedAttachmentPaths.clear();
    c.pendingBaseline.clear();
  }

  void _acceptedSubmission(Conversation c) {
    if (c.outboxPhase != 'queued' &&
        c.outboxPhase != 'visualize' &&
        c.draft.trim() == (c.unresolvedDraft ?? c.unresolvedText)?.trim()) {
      c.draft = '';
    }
    final accepted = c.attachments
        .where((a) => c.submittedAttachmentPaths.contains(a.path))
        .toList();
    c.attachments.removeWhere(
      (a) => c.submittedAttachmentPaths.contains(a.path),
    );
    _clearSubmission(c);
    for (final a in accepted) {
      unawaited(File(a.path).delete().catchError((_) => File(a.path)));
    }
  }

  Future<void> acknowledgeUncertain({bool requeueSteer = false}) async {
    final c = active;
    if (c == null || c.steerInFlight) return;
    final text = c.unresolvedText;
    if (requeueSteer && hasUnconfirmedSteer(c) && text != null) {
      c.queuedMessages.insert(0, text);
    }
    // Explicit user action only; a reconnect never resubmits an uncertain prompt.
    _clearSubmission(c);
    _changed();
    _drainQueue(c);
  }

  Future<void> interrupt() async {
    final c = active;
    if (c == null || !connected || !c.owned || !c.attached) return;
    try {
      await gateway!.rpc('session.interrupt', {
        'session_id': c.wireId,
        if (gateway!.canonical) 'execution_generation': c.generation,
        'profile': settings!.profile,
      });
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  Future<void> answer(Approval approval, bool allow) =>
      answerChoice(approval, allow ? 'once' : 'deny');

  final Set<Approval> _answering = {};
  Future<void> answerChoice(Approval approval, String choice) async {
    if (!approvals.contains(approval) ||
        _answering.contains(approval) ||
        !approval.choices.contains(choice) ||
        !['once', 'deny', 'session'].contains(choice)) {
      return;
    }
    if (!connected ||
        !conversations.any(
          (c) => c.id == approval.sessionId && c.owned && c.attached,
        )) {
      error = 'Esta conversa não está disponível para ações neste app.';
      notifyListeners();
      return;
    }
    final c = conversations.firstWhere((c) => c.id == approval.sessionId);
    if (approval.canonical &&
        approval.params['execution_generation'] != c.generation) {
      approvals.remove(approval);
      error = 'Este pedido expirou. Atualize a conversa.';
      notifyListeners();
      return;
    }
    try {
      _answering.add(approval);
      if (approval.canonical) {
        await gateway!.rpc('approval.respond', {
          'session_id': c.wireId,
          'execution_generation': approval.params['execution_generation'],
          'prompt_id': approval.id,
          'choice': choice,
          'profile': settings!.profile,
        });
      } else {
        await gateway!.answer(approval.id, choice);
      }
      approvals.remove(approval);
    } catch (e) {
      error = '$e';
    } finally {
      _answering.remove(approval);
    }
    notifyListeners();
  }

  Future<void> answerClarify(
    Approval prompt,
    Map<String, String> answers, {
    bool cancel = false,
  }) async {
    final c = conversations
        .where((c) => c.id == prompt.sessionId && c.owned && c.attached)
        .firstOrNull;
    if (!connected || c == null || !approvals.contains(prompt)) return;
    if (prompt.canonical &&
        prompt.params['execution_generation'] != c.generation) {
      approvals.remove(prompt);
      error = 'Esta pergunta expirou. Atualize a conversa.';
      notifyListeners();
      return;
    }
    try {
      if (prompt.canonical) {
        await gateway!.rpc('clarify.respond', {
          'session_id': c.wireId,
          'execution_generation': prompt.params['execution_generation'],
          'prompt_id': prompt.id,
          'answer': answers.values.join('\n'),
          'profile': settings!.profile,
        });
      } else {
        await gateway!.respond(
          prompt.id,
          cancel
              ? {'outcome': 'cancelled'}
              : {'answers': answers, 'outcome': 'submitted'},
        );
      }
      approvals.remove(prompt);
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
  }

  void _onEvent(Json e) {
    final type = e['type'];
    final p = object(e['payload']);
    if (type == '_disconnected') {
      connected = false;
      _attachTimer?.cancel();
      for (final c in conversations) {
        c.attached = false;
        c.yolo = null;
        c.approvalsOff = false;
      }
      error = 'Conexão perdida. Seu rascunho está salvo. Reconectando…';
      _scheduleReconnect();
      notifyListeners();
      return;
    }
    if (type == '_protocol_error') {
      error = 'O gateway enviou uma resposta incompatível.';
      notifyListeners();
      return;
    }
    final wireSid = '${e['session_id'] ?? p['session_id'] ?? ''}';
    final routed = conversations
        .where(
          (c) =>
              c.id == wireSid ||
              c.runtimeId == wireSid ||
              c.resolvedId == wireSid,
        )
        .firstOrNull;
    final sid = routed?.id ?? wireSid;
    if ([
      '_approval',
      'approval.request',
      '_clarify',
      'clarify.request',
    ].contains(type)) {
      if (routed?.owned != true) return;
      final id = '${e['id'] ?? p['prompt_id'] ?? p['request_id']}';
      if (!approvals.any((a) => a.id == id)) {
        approvals.add(
          Approval(
            id,
            sid,
            {
              ...p,
              'execution_generation':
                  e['execution_generation'] ?? p['execution_generation'],
            },
            canonical: !'$type'.startsWith('_'),
            kind: '$type'.contains('clarify') ? 'clarify' : 'approval',
          ),
        );
      }
      notifyListeners();
      return;
    }
    if ([
      'request.cancel',
      'approval.settled',
      'clarify.settled',
    ].contains(type)) {
      approvals.removeWhere((a) => a.id == '${p['id'] ?? p['prompt_id']}');
      notifyListeners();
      return;
    }
    final c = conversations
        .where((c) => c.id == sid || c.runtimeId == sid || c.resolvedId == sid)
        .firstOrNull;
    if (c == null) return;
    final sequence = (e['seq'] as num?)?.toInt();
    final epoch = '${e['replay_epoch'] ?? c.epoch}';
    if (epoch != c.epoch) {
      c.lastSequence = 0;
      c.epoch = epoch;
    }
    if (sequence != null && sequence <= c.lastSequence) return;
    if (sequence != null) c.lastSequence = sequence;
    if (e['execution_generation'] is num) {
      c.generation = (e['execution_generation'] as num).toInt();
    }
    switch (type) {
      case 'message.start':
        c.pendingSession = false;
        c.turnRevision++;
        c.running = true;
        _workingMessage(c);
      case 'reasoning.delta':
      case 'message.delta':
        if (!c.running) c.turnRevision++;
        c.running = true;
        final message = _workingMessage(c);
        if (type == 'reasoning.delta') {
          final reasoning =
              message.activities.lastOrNull?['kind'] == 'reasoning' &&
                  message.activities.lastOrNull?['complete'] != true
              ? message.activities.last
              : null;
          if (reasoning == null) {
            message.activities.add({
              'kind': 'reasoning',
              'status': 'running',
              'name': 'Raciocínio',
              'output': textContent(p['text']),
              'complete': false,
            });
          } else {
            reasoning['output'] =
                '${reasoning['output']}${textContent(p['text'])}';
          }
        } else {
          for (final a in message.activities) {
            if (a['kind'] == 'reasoning') a['complete'] = true;
          }
          message.text += textContent(p['text']);
        }
      case 'message.complete':
        c.turnRevision++;
        final last = c.messages.lastOrNull;
        if (last?.role == 'assistant' && last!.streaming) {
          if (textContent(p['text']).isNotEmpty) {
            last.text = textContent(p['text']);
          }
          last.streaming = false;
          last.workEndedAt = DateTime.now();
          for (final a in last.activities) {
            if (a['kind'] == 'reasoning') {
              a['complete'] = true;
            } else if (a['complete'] != true && a['kind'] != 'commentary') {
              final outcome = p['outcome'] ?? p['status'];
              if (['cancelled', 'canceled', 'interrupted'].contains(outcome)) {
                a.addAll({'status': 'interrupted', 'complete': true});
              } else if (['failed', 'error'].contains(outcome) ||
                  p['is_error'] == true) {
                a.addAll({'status': 'failed', 'complete': true});
              } else {
                a['status'] = 'unconfirmed';
              }
            }
          }
        } else if (textContent(p['text']).isNotEmpty) {
          c.messages.add(
            ChatMessage(
              id: const Uuid().v4(),
              role: 'assistant',
              text: textContent(p['text']),
            ),
          );
        }
        c.running = false;
        c.turnStartedAt = null;
        c.tools.clear();
        if (last != null && !last.activities.any((a) => a['tool_id'] != null)) {
          unawaited(_hydrateCompletedActivity(c, last));
        }
      case 'tool.start':
        c.pendingSession = false;
        if (!c.running) c.turnRevision++;
        c.running = true;
        c.tools['${p['tool_id']}'] = p;
        final message = _workingMessage(c);
        if (message.text.isNotEmpty) {
          message.activities.add({
            'kind': 'commentary',
            'text': message.text,
            'complete': true,
          });
          message.text = '';
        }
        for (final a in message.activities) {
          if (a['kind'] == 'reasoning') a['complete'] = true;
        }
        if (!message.activities.any(
          (a) => p['tool_id'] != null && a['tool_id'] == p['tool_id'],
        )) {
          message.activities.add({
            ...p,
            'status': p['status'] ?? 'running',
            'complete': p['complete'] == true,
          });
        }
      case 'tool.progress':
        for (final message in c.messages.reversed) {
          final activity = message.activities
              .where(
                (a) => '${p['tool_id'] ?? ''}'.isNotEmpty
                    ? a['tool_id'] == p['tool_id']
                    : a['name'] == p['name'] && a['complete'] != true,
              )
              .lastOrNull;
          if (activity != null) {
            activity['progress'] = p;
            break;
          }
        }
      case 'tool.complete':
        c.tools.remove('${p['tool_id']}');
        for (final message in c.messages.reversed) {
          final activity = message.activities
              .where((a) => a['tool_id'] == p['tool_id'])
              .firstOrNull;
          if (activity != null) {
            if (activity['status'] == 'unconfirmed') activity.remove('status');
            activity.addAll({...p, 'complete': true});
            break;
          }
        }
      case 'session.title':
        c.title = p['title'] ?? c.title;
      case 'session.info':
        _updateApprovalInfo(c, p);
        c.model = p['model'] ?? c.model;
        c.provider = p['provider'] ?? c.provider;
        c.effort = p['reasoning_effort'] ?? c.effort;
        if (p['cwd'] case final String directory) {
          c.workingDirectory = directory;
        }
        if (p['running'] is bool) {
          if (c.running != p['running']) c.turnRevision++;
          c.running = p['running'];
          if (c.running) {
            c.turnStartedAt ??= parseTimestamp(p['turn_started_at']);
            _workingMessage(c);
          } else {
            for (final a in c.messages.lastOrNull?.activities ?? <Json>[]) {
              if (a['complete'] != true) a['status'] = 'unconfirmed';
            }
          }
        }
      case 'session.replay_gap':
        unawaited(open(c));
      case 'error':
        error = p['message'] ?? 'O Hermes encontrou um erro.';
    }
    _changed();
    if (type == 'message.complete') _drainQueue(c);
  }

  void _updateApprovalInfo(Conversation c, Json info) {
    if (info['yolo'] case final bool yolo) c.yolo = yolo;
    if (info['approval_mode'] case final String mode) {
      c.approvalsOff = mode == 'off';
    }
  }

  Future<void> _hydrateCompletedActivity(
    Conversation c,
    ChatMessage message,
  ) async {
    final transport = gateway;
    if (transport == null || !c.owned || c.running) return;
    final prompt = c.messages.where((m) => m.role == 'user').lastOrNull?.text;
    try {
      final page = await transport.request(
        'GET',
        '/api/sessions/${Uri.encodeComponent(c.historyId)}/messages',
        query: {
          'limit': '100',
          'order': 'latest',
          'inline_images': 'false',
          'include_compacted': 'true',
        },
      );
      if (_disposed ||
          gateway != transport ||
          c.running ||
          !identical(c.messages.lastOrNull, message)) {
        return;
      }
      final rows = [
        for (final (index, raw) in (page['messages'] as List? ?? []).indexed)
          if (object(raw)['display_kind'] != 'hidden')
            ChatMessage.fromJson(object(raw), index),
      ];
      final userIndex = rows.lastIndexWhere((m) => m.role == 'user');
      if (userIndex < 0 || rows[userIndex].text != prompt) return;
      final shown = presentationMessages(rows.sublist(userIndex));
      final finalReply = shown.where((m) => m.role == 'assistant').lastOrNull;
      if (finalReply == null || finalReply.text.trim() != message.text.trim()) {
        return;
      }
      if (finalReply.activities.isNotEmpty) {
        // This fallback is used only when live tool events were suppressed.
        message.activities.removeWhere((a) => a['kind'] == 'commentary');
        message.activities.addAll(finalReply.activities);
        _changed();
      }
    } catch (_) {
      // A reply stays usable if optional detail hydration fails. Opening the
      // session later uses the normal history path and can recover its steps.
    }
  }

  Future<void> disconnect() async {
    await save();
    _reconnectTimer?.cancel();
    _attachTimer?.cancel();
    await _subscription?.cancel();
    await gateway?.dispose(forgetAuth: true);
    gateway = null;
    settings = null;
    active = null;
    connected = false;
    conversations.clear();
    approvals.clear();
    await prefs.remove('connection');
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    _reconnectTimer?.cancel();
    _attachTimer?.cancel();
    unawaited(save());
    unawaited(_subscription?.cancel());
    unawaited(gateway?.dispose());
    super.dispose();
  }
}
