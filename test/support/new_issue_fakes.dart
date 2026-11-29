import 'dart:async';

import 'package:hermes_droid/gateway.dart';
import 'package:hermes_droid/models.dart';

import 'issue_fakes.dart';

class SkillsGateway extends IssueGateway {
  Map<String, String> contents = {
    'writing/review': '---\nname: review\ndescription: Revisar texto\n---\n\nRevise o texto informado.',
  };
  bool rejectWrite = false, ignoreWrite = false, rejectReadback = false;
  bool wrote = false;
  Completer<Json>? pendingSkills;
  SkillsGateway() {
    skills = [
      {
        'name': 'writing/review',
        'load_name': 'writing/review',
        'display_name': 'Revisar texto',
        'description': 'Melhore a clareza e a organização de um texto.',
        'enabled': true,
        'provenance': 'agent',
        'use_count': 8,
      },
      {
        'name': 'planning',
        'display_name': 'Planejar o dia',
        'description': 'Organize tarefas e prioridades.',
        'enabled': true,
        'provenance': 'agent',
        'use_count': 6,
      },
      {
        'name': 'code-review',
        'display_name': 'Revisar código',
        'description': 'Encontre erros e sugira melhorias.',
        'enabled': true,
        'provenance': 'bundled',
        'use_count': 5,
      },
      {
        'name': 'research',
        'display_name': 'Pesquisar',
        'description': 'Investigue um assunto e reúna fontes.',
        'enabled': true,
        'provenance': 'hub',
        'use_count': 4,
      },
      {
        'name': 'summarize',
        'display_name': 'Resumir',
        'description': 'Destaque os pontos essenciais.',
        'enabled': true,
        'provenance': 'external',
        'use_count': 1,
      },
      {
        'name': 'paused',
        'display_name': 'Skill pausada',
        'description': 'Exemplo desabilitado neste perfil.',
        'enabled': false,
        'provenance': 'agent',
      },
    ];
  }
  @override
  Future<Json> request(
    String method,
    String path, {
    Json? body,
    Map<String, String> query = const {},
  }) async {
    if (path != '/api/skills' && !path.startsWith('/api/skills/')) {
      return super.request(method, path, body: body, query: query);
    }
    calls.add({'method': method, 'path': path, 'body': body, 'query': query});
    if (fail ||
        method == 'PUT' && rejectWrite ||
        method == 'GET' && wrote && rejectReadback) {
      throw GatewayFailure('Synthetic permission/readback failure');
    }
    if (path == '/api/skills') {
      return pendingSkills?.future ??
          {
            'items': skills.map((s) => {...s}).toList(),
          };
    }
    if (path == '/api/skills/toggle' && !ignoreWrite) {
      skills.firstWhere(
        (s) => (s['load_name'] ?? s['name']) == body!['name'],
      )['enabled'] = body!['enabled'];
    }
    if (path == '/api/skills/content') {
      final id = '${body?['name'] ?? query['name']}';
      if (method == 'PUT') {
        wrote = true;
        if (!ignoreWrite) contents[id] = body!['content'];
      }
      return {
        'name': id,
        'content':
            contents[id] ?? '# Skill de demonstração\n\nConteúdo fictício.',
        'path': '/private/not-for-display/SKILL.md',
      };
    }
    return {'ok': true};
  }
}

class EphemeralGateway extends IssueGateway {
  int created = 0, resumed = 0;
  bool rejectCreate = false;
  @override
  Future<Json> create(String requestId, {String? title}) async {
    if (rejectCreate) throw GatewayFailure('Servidor indisponível');
    return {
      'session_id': 'runtime-${++created}',
      'messages': [],
      'info': {'model': 'same', 'provider': 'one'},
    };
  }

  @override
  Future<Json> rpc(String method, Json params, {String? requestId}) async {
    if (method == 'session.resume') {
      resumed++;
      throw GatewayFailure('Session not found');
    }
    return super.rpc(method, params, requestId: requestId);
  }
}
