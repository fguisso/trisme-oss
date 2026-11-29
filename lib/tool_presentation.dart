import 'dart:convert';

import 'package:flutter/material.dart';

import 'models.dart';

Json structured(dynamic value) {
  if (value is Map) return object(value);
  if (value is String) {
    try {
      return object(jsonDecode(value));
    } on FormatException {
      return {};
    }
  }
  return {};
}

String toolText(dynamic value) => value == null
    ? ''
    : value is String
    ? value
    : const JsonEncoder.withIndent('  ').convert(value);

enum ToolFamily { terminal, read, search, edit, delegate, skills, generic }

class ToolPresentation {
  final Json activity;
  late final String name =
      '${activity['name'] ?? activity['tool_name'] ?? 'Ferramenta'}';
  late final dynamic rawArgs =
      activity['args'] ??
      activity['arguments'] ??
      activity['input'] ??
      activity['args_text'];
  late final dynamic rawResult =
      activity['output'] ?? activity['result'] ?? activity['result_text'];
  late final Json args = structured(rawArgs);
  late final Json result = structured(rawResult);
  late final int? exitCode = int.tryParse(
    '${activity['exit_code'] ?? result['exit_code']}',
  );
  bool _error(dynamic value) =>
      value == true ||
      value is String && value.trim().isNotEmpty ||
      value is Map && value.isNotEmpty;
  bool get failed =>
      activity['is_error'] == true ||
      result['is_error'] == true ||
      _error(activity['error']) ||
      _error(result['error']) ||
      exitCode != null && exitCode != 0 ||
      ['failed', 'error'].contains(activity['status']) ||
      ['failed', 'error'].contains(result['status']);
  bool get interrupted =>
      ['cancelled', 'canceled', 'interrupted'].contains(activity['status']) ||
      ['cancelled', 'canceled', 'interrupted'].contains(result['status']) ||
      activity['cancelled'] == true;
  bool get completed =>
      activity['complete'] == true ||
      exitCode != null ||
      [
        'completed',
        'complete',
        'success',
        'succeeded',
        'done',
      ].contains(activity['status']) ||
      [
        'completed',
        'complete',
        'success',
        'succeeded',
        'done',
      ].contains(result['status']);
  bool get active =>
      !completed &&
      !failed &&
      !interrupted &&
      activity['status'] != 'unconfirmed' &&
      (['running', 'executing', 'in_progress'].contains(activity['status']));
  String get status => interrupted
      ? 'Interrompido'
      : failed
      ? 'Falhou'
      : activity['status'] == 'unconfirmed'
      ? 'Resultado não confirmado'
      : completed
      ? 'Concluído'
      : active
      ? 'Em execução'
      : 'Estado não confirmado';
  String? first(List<String> keys) {
    for (final key in keys) {
      if (args[key] is String && (args[key] as String).isNotEmpty) {
        return args[key];
      }
    }
    return null;
  }

  String? get command => first(['command', 'cmd', 'code']);
  String? get path => first(['path', 'file_path', 'file', 'target']);
  String? get query => first(['query', 'pattern', 'url']);
  String? get task => first(['task', 'prompt', 'description', 'goal']);
  String? get skill => first(['name', 'skill', 'skill_name']);
  ToolFamily get family {
    // Exact native names from Hermes live args/result and historical function
    // arguments/tool_call_id. Unknown/MCP names deliberately keep the fallback.
    if (['terminal', 'execute_code'].contains(name) && command != null) {
      return ToolFamily.terminal;
    }
    if (name == 'read_file' && path != null) return ToolFamily.read;
    if (['search_files', 'web_search', 'web_extract'].contains(name) &&
        (query ?? path) != null) {
      return ToolFamily.search;
    }
    if (['patch', 'write_file'].contains(name) &&
        (path != null || first(['patch']) != null)) {
      return ToolFamily.edit;
    }
    if (name == 'delegate_task' && task != null) return ToolFamily.delegate;
    if (name == 'skills_list' ||
        ['skill_view', 'skill_manage'].contains(name) && skill != null) {
      return ToolFamily.skills;
    }
    return ToolFamily.generic;
  }

  String get summary => switch (family) {
    ToolFamily.terminal => 'Comando · $command',
    ToolFamily.read => 'Leitura · $path',
    ToolFamily.search => 'Busca · ${query ?? path}',
    ToolFamily.edit => 'Edição · ${path ?? 'patch'}',
    ToolFamily.delegate => 'Subagente · $task',
    ToolFamily.skills =>
      name == 'skills_list'
          ? 'Listando skills'
          : name == 'skill_view'
          ? '${activity['complete'] == true && !failed ? 'Skill carregada' : 'Carregando skill'} · $skill'
          : '${['view', 'read'].contains(args['action'])
                ? 'Leitura de skill'
                : ['create', 'edit', 'patch', 'delete', 'write'].contains(args['action'])
                ? 'Alteração de skill'
                : 'Gerenciando skill'} · $skill',

    ToolFamily.generic =>
      '${activity['summary'] ?? name}${activity['context'] == null || activity['summary'] != null ? '' : ' · ${activity['context']}'}',
  };
  IconData get icon => switch (family) {
    ToolFamily.terminal => Icons.terminal_rounded,
    ToolFamily.read => Icons.description_outlined,
    ToolFamily.search => Icons.search,
    ToolFamily.edit => Icons.edit_note,
    ToolFamily.delegate => Icons.account_tree_outlined,
    ToolFamily.skills => Icons.auto_awesome_outlined,
    ToolFamily.generic => Icons.build_outlined,
  };
  String get output => result['stdout'] is String || result['output'] is String
      ? [
          result['stdout'] ?? result['output'],
          if (result['stderr'] != null) result['stderr'],
        ].join('\n')
      : toolText(rawResult);
  String? get diff => family == ToolFamily.edit
      ? (activity['inline_diff'] is String
            ? activity['inline_diff']
            : result['diff'] is String
            ? result['diff']
            : null)
      : null;
  ToolPresentation(this.activity);
}
