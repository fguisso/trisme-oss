import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'gateway.dart';
import 'models.dart';
import 'skills.dart';
import 'visualize_prompt.dart';

typedef ComposerQuery = ({bool skill, int start, int end, String search});
typedef _Option = ({String name, String description, String insert});
const _visualizeOption = (
  name: visualizeCommand,
  description: 'Cria gráficos, diagramas e simulações no chat',
  insert: visualizeCommand,
);

final _trigger = RegExp(
  r'(?:^|\s)(?:\$([a-z0-9_./-]*)|/([a-z0-9_-]*))$',
  caseSensitive: false,
);
final _skillSuffix = RegExp(r'^[a-z0-9_./-]*', caseSensitive: false);
final _commandSuffix = RegExp(r'^[a-z0-9_-]*', caseSensitive: false);

ComposerQuery? composerQuery(TextEditingValue value) {
  final selection = value.selection;
  // Read the typed prefix even before the keyboard commits its composing text.
  if (!selection.isValid ||
      !selection.isCollapsed ||
      selection.end > value.text.length) {
    return null;
  }
  final caret = selection.end;
  final match = _trigger.firstMatch(value.text.substring(0, caret));
  if (match == null || match.end != caret) return null;
  final skill = match[1] != null;
  final search = (match[1] ?? match[2])!;
  final start = caret - search.length - 1;
  final suffix = (skill ? _skillSuffix : _commandSuffix).stringMatch(
    value.text.substring(caret),
  )!;
  return (
    skill: skill,
    start: start,
    end: caret + suffix.length,
    search: search,
  );
}

class ComposerSuggestions extends StatefulWidget {
  final ChatStore store;
  final TextEditingController controller;
  final ValueChanged<TextEditingValue> onSelect;

  const ComposerSuggestions({
    super.key,
    required this.store,
    required this.controller,
    required this.onSelect,
  });

  @override
  State<ComposerSuggestions> createState() => _ComposerSuggestionsState();
}

class _ComposerSuggestionsState extends State<ComposerSuggestions> {
  SkillCatalog? _skills;
  HermesGateway? _commandGateway;
  int? _commandRevision;
  String? _commandSession;
  Future<List<_Option>>? _commands;

  @override
  void dispose() {
    _skills?.dispose();
    super.dispose();
  }

  Future<List<_Option>> _loadCommands(
    HermesGateway gateway,
    String? session,
  ) async {
    final scope = {'profile': gateway.settings.profile, 'session_id': ?session};
    try {
      final catalog = await gateway.rpc('commands.catalog', scope);
      final categories = catalog['categories'] as List? ?? [];
      final skills = <String>{
        for (final name in object(catalog['skills']).keys) name.toLowerCase(),
      };
      final rows = categories.isEmpty
          ? catalog['pairs'] as List? ?? []
          : [
              for (final category in categories)
                ...?object(category)['pairs'] as List?,
            ];
      if (rows.isNotEmpty) {
        return [
          for (final row in rows)
            if (row is List &&
                row.isNotEmpty &&
                row.first is String &&
                !skills.contains((row.first as String).toLowerCase()))
              (
                name: row.first as String,
                description: row.length > 1 ? '${row[1] ?? ''}' : '',
                insert: row.first as String,
              ),
        ];
      }
    } on GatewayFailure catch (error) {
      if (error.code != -32601) rethrow;
    }
    final result = await gateway.rpc('complete.slash', {'text': '/', ...scope});
    return [
      for (final raw in result['items'] as List? ?? [])
        if (object(raw) case {'text': final String name}
            when object(raw)['kind'] != 'skill')
          (
            name: name,
            description: '${object(raw)['meta'] ?? ''}',
            insert: name,
          ),
    ];
  }

  void _select(ComposerQuery query, String insert) {
    final current = widget.controller.value;
    if (query != composerQuery(current)) return;
    final hasSpace =
        query.end < current.text.length &&
        current.text[query.end].trim().isEmpty;
    final replacement = hasSpace ? insert : '$insert ';
    widget.onSelect(
      TextEditingValue(
        text: current.text.replaceRange(query.start, query.end, replacement),
        selection: TextSelection.collapsed(
          offset: query.start + replacement.length + (hasSpace ? 1 : 0),
        ),
      ),
    );
  }

  Widget _panel(
    BuildContext context,
    ComposerQuery query,
    List<_Option> options, {
    String? status,
  }) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final needle = query.search.toLowerCase();
    final seen = <String>{};
    final results = [
      for (final option in options)
        if (option.name.isNotEmpty &&
            (option.name.toLowerCase().contains(needle) ||
                option.description.toLowerCase().contains(needle)) &&
            seen.add(option.name.toLowerCase()))
          option,
    ];
    final available =
        (MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom -
        MediaQuery.paddingOf(context).vertical);
    return Container(
      key: const ValueKey('composer_suggestions'),
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      constraints: BoxConstraints(
        maxHeight: (available * .28).clamp(48.0, 192.0),
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: results.isEmpty
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Text(
                    status ??
                        (query.skill
                            ? 'Nenhuma skill encontrada'
                            : 'Nenhum comando encontrado'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            : ListView.builder(
                key: ValueKey((query.skill, query.search)),
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: results.length,
                itemBuilder: (context, index) {
                  final option = results[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      query.skill
                          ? Icons.bolt_outlined
                          : Icons.terminal_rounded,
                      size: 20,
                    ),
                    title: Text(
                      option.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: option.description.isEmpty
                        ? null
                        : Text(
                            option.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onTap: () => _select(query, option.insert),
                  );
                },
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.controller,
    builder: (context, value, _) {
      final query = composerQuery(value);
      if (query == null) return const SizedBox.shrink();
      final gateway = widget.store.gateway;
      if (!widget.store.connected || gateway == null) {
        return _panel(
          context,
          query,
          query.skill ? [] : [_visualizeOption],
          status: 'Conecte ao Hermes para ver as sugestões.',
        );
      }
      if (query.skill) {
        final catalog = _skills ??= SkillCatalog(widget.store);
        return ListenableBuilder(
          listenable: catalog,
          builder: (context, _) => _panel(context, query, [
            for (final skill in eligibleSkills(
              catalog.items,
              gateway.settings.profile,
            ))
              (
                name: skillId(skill),
                description: '${skill['description'] ?? ''}',
                insert: query.start == 0
                    ? 'Use a skill "${skillId(skill)}".'
                    : '(use a skill "${skillId(skill)}")',
              ),
          ], status: catalog.loading ? 'Carregando skills…' : catalog.error),
        );
      }
      final revision = widget.store.skillsRevision;
      final active = widget.store.active;
      final session = active?.attached == true ? active?.wireId : null;
      if (_commandGateway != gateway ||
          _commandRevision != revision ||
          _commandSession != session) {
        _commandGateway = gateway;
        _commandRevision = revision;
        _commandSession = session;
        _commands = _loadCommands(gateway, session);
      }
      return FutureBuilder(
        future: _commands,
        builder: (context, snapshot) => _panel(
          context,
          query,
          [
            _visualizeOption,
            if (snapshot.connectionState == ConnectionState.done)
              ...?snapshot.data,
          ],
          status: switch (snapshot.connectionState) {
            ConnectionState.done when snapshot.hasError =>
              'Não foi possível consultar os comandos do Hermes.',
            ConnectionState.done => null,
            _ => 'Carregando comandos…',
          },
        ),
      );
    },
  );
}
