import 'dart:async';
import 'dart:io';

import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_droid/chat_store.dart';
import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/models.dart';
import 'package:hermes_droid/voice.dart';

class IssueGateway extends HermesGateway {
  final calls = <Json>[];
  final yolo = <String, String>{};
  List<Json> skills = [
    for (var i = 0; i < 6; i++)
      {
        'name': 'skill-$i',
        'enabled': true,
        'description': 'Skill sintética $i',
        'use_count': 6 - i,
      },
  ];
  List<Json> jobs = [];
  List<Json> channels = [];
  bool fail = false;
  bool expensive = false;
  int transcriptions = 0;
  Completer<String>? pendingTranscript;
  IssueGateway()
    : super(const ConnectionSettings(url: 'https://hermes.example'));
  @override
  Future<Json> rpc(String method, Json params, {String? requestId}) async {
    calls.add({'method': method, ...params});
    if (fail) throw GatewayFailure('Falha sintética');
    if (method == 'session.steer') return {'status': 'queued'};
    final id = '${params['session_id']}';
    if (params['key'] == 'yolo') {
      if (method == 'config.set') yolo[id] = '${params['value']}';
      return {'key': 'yolo', 'scope': 'session', 'value': yolo[id] ?? '0'};
    }
    if (params['key'] == 'model' &&
        expensive &&
        params['confirm_expensive_model'] != true) {
      return {'confirm_required': true};
    }
    return {};
  }

  @override
  Future<Json> request(
    String method,
    String path, {
    Json? body,
    Map<String, String> query = const {},
  }) async {
    calls.add({'method': method, 'path': path, 'body': body, 'query': query});
    if (fail) throw GatewayFailure('Falha sintética');
    if (path == '/api/skills') return {'items': skills};
    if (path == '/api/cron/jobs') return {'items': jobs};
    if (path == '/api/messaging/platforms') return {'platforms': channels};
    if (path == '/api/config') {
      return {
        'agent': {'reasoning_effort': 'medium'},
      };
    }
    return {};
  }

  @override
  Future<String> transcribe(String path) async {
    transcriptions++;
    if (fail) throw GatewayFailure('Falha sintética STT');
    return pendingTranscript?.future ?? 'Texto transcrito sintético';
  }
}

class IssueStore extends ChatStore {
  IssueStore(super.prefs);
  @override
  Future<void> open(Conversation c, {bool retry = false}) async {
    active = c;
    c.attached = true;
    notifyListeners();
  }

  @override
  Future<List<Json>> modelOptions() async => [
    {'provider': 'one', 'provider_name': 'Provedor A', 'model': 'same'},
    {'provider': 'two', 'provider_name': 'Provedor B', 'model': 'same'},
    {'provider': 'two', 'provider_name': 'Provedor B', 'model': 'other'},
  ];
}

Future<IssueStore> issueStore() async {
  SharedPreferences.setMockInitialValues({});
  final s = IssueStore(await SharedPreferences.getInstance())
    ..settings = const ConnectionSettings(url: 'https://hermes.example')
    ..connected = true
    ..hasMoreSessions = false
    ..gateway = IssueGateway();
  final c =
      Conversation(id: 'synthetic', title: 'Conversa sintética', owned: true)
        ..attached = true
        ..loaded = true
        ..model = 'same'
        ..provider = 'one'
        ..effort = 'medium';
  s.active = c;
  s.conversations.add(c);
  return s;
}

class FakeVoiceRecorder implements VoiceRecorder {
  bool permitted = true;
  int starts = 0, stops = 0, cancels = 0;
  String? path;
  final events = StreamController<RecordState>.broadcast();
  @override
  Stream<RecordState> get states => events.stream;
  @override
  Future<bool> hasPermission() async => permitted;
  @override
  Future<void> start(String path) async {
    this.path = path;
    starts++;
    await File(path).writeAsBytes(List.filled(128, 0));
  }

  @override
  Future<String?> stop() async {
    stops++;
    return path;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> dispose() async {
    await events.close();
  }
}
