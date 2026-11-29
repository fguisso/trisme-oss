import 'dart:math';

import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'models.dart';
import 'skills.dart';

List<Json> chooseSkills(List<Json> catalog, String profile, {Random? random}) {
  final eligible = eligibleSkills(catalog, profile);
  // `usage` includes views/patches. Rank only by a complete invocation metric;
  // otherwise sample once per screen/catalog refresh, never per rebuild.
  if (eligible.isNotEmpty &&
      eligible.every((s) => s['use_count'] is num && s['use_count'] >= 0) &&
      eligible.any((s) => s['use_count'] > 0)) {
    eligible.sort((a, b) {
      final count = (b['use_count'] as num).compareTo(a['use_count'] as num);
      return count != 0
          ? count
          : '${a['load_name'] ?? a['name']}'.compareTo(
              '${b['load_name'] ?? b['name']}',
            );
    });
  } else {
    eligible.shuffle(random ?? Random());
  }
  return eligible.take(4).toList();
}

class SkillSuggestions extends StatefulWidget {
  final ChatStore store;
  final Future<void> Function(String) start;
  const SkillSuggestions({super.key, required this.store, required this.start});
  @override
  State<SkillSuggestions> createState() => _SkillSuggestionsState();
}

class _SkillSuggestionsState extends State<SkillSuggestions> {
  late final catalog = SkillCatalog(widget.store);
  List<Json> suggestions = [];
  List<Json>? lastItems;
  @override
  void dispose() {
    catalog.dispose();
    super.dispose();
  }

  Future<void> _apply(Json skill) async {
    final s = widget.store;
    if (!s.connected || (s.active != null && !s.canWrite)) return;
    final prompt = 'Use a skill "${skillId(skill)}" para me ajudar.';
    final c = s.active;
    if (c != null) {
      s.appendDraft(c, prompt);
    } else {
      await widget.start(prompt);
    }
  }

  Future<void> _pick() async {
    final scope = widget.store.settings?.scope;
    final gateway = widget.store.gateway;
    final conversation = widget.store.active;
    final skill = await pickSkill(context, widget.store);
    if (!mounted ||
        skill == null ||
        widget.store.gateway != gateway ||
        widget.store.settings?.scope != scope ||
        widget.store.active != conversation) {
      return;
    }
    await _apply(skill);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: catalog,
    builder: (context, _) {
      if (!identical(lastItems, catalog.items)) {
        lastItems = catalog.items;
        suggestions = chooseSkills(
          catalog.items,
          widget.store.settings?.profile ?? '',
        );
      }
      final enabled =
          widget.store.connected &&
          (widget.store.active == null || widget.store.canWrite);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (catalog.loading) const LinearProgressIndicator(),
          if (catalog.error != null)
            Text(catalog.error!, textAlign: TextAlign.center),
          if (!catalog.loading && catalog.error == null && suggestions.isEmpty)
            const Text(
              'As skills deste perfil aparecerão aqui quando estiverem disponíveis.',
              textAlign: TextAlign.center,
            ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final skill in suggestions)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Tooltip(
                    message: '${skill['description'] ?? skillId(skill)}',
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(
                        skillLabel(skill).split('/').last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: enabled ? () => _apply(skill) : null,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('all_skills'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Skills'),
                onPressed: enabled ? _pick : null,
              ),
            ],
          ),
          IconButton(
            tooltip: 'Atualizar skills',
            onPressed: catalog.loading ? null : catalog.reload,
            icon: const Icon(Icons.refresh, size: 18),
          ),
        ],
      );
    },
  );
}
