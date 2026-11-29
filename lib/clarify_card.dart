import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'models.dart';

class ClarifyCard extends StatefulWidget {
  final ChatStore store;
  final Approval prompt;
  const ClarifyCard({super.key, required this.store, required this.prompt});
  @override
  State<ClarifyCard> createState() => _ClarifyCardState();
}

class _ClarifyCardState extends State<ClarifyCard> {
  bool get enabled =>
      widget.store.connected &&
      widget.store.conversations.any(
        (c) => c.id == widget.prompt.sessionId && c.owned && c.attached,
      );
  final Map<String, TextEditingController> answers = {};
  final Map<String, Set<String>> picks = {};
  late final List<Json> questions = widget.prompt.canonical
      ? [
          {'qid': widget.prompt.id, ...widget.prompt.params},
        ]
      : (widget.prompt.params['questions'] as List? ?? []).map(object).toList();
  @override
  void initState() {
    super.initState();
    for (final q in questions) {
      final id = '${q['qid']}';
      answers[id] = TextEditingController(
        text: object(widget.prompt.params['answers'])[id] ?? '',
      );
      picks[id] = {};
    }
  }

  @override
  void dispose() {
    for (final c in answers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(18),
    ),
    constraints: BoxConstraints(
      maxHeight:
          (MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom) *
          .4,
    ),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'O Hermes tem uma pergunta',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          for (final q in questions) ...[
            const SizedBox(height: 12),
            Text('${q['question'] ?? ''}'),
            if ((q['choices'] as List? ?? []).isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final raw in q['choices'])
                    FilterChip(
                      label: Text('$raw'),
                      selected: picks['${q['qid']}']!.contains('$raw'),
                      onSelected: enabled
                          ? (selected) => setState(() {
                              final set = picks['${q['qid']}']!;
                              if (q['multi_select'] != true) set.clear();
                              if (selected) {
                                set.add('$raw');
                              } else {
                                set.remove('$raw');
                              }
                              answers['${q['qid']}']!.text = set.join(', ');
                            })
                          : null,
                    ),
                ],
              ),
            TextField(
              controller: answers['${q['qid']}'],
              enabled: enabled,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(
                hintText: 'Escreva ou ajuste sua resposta',
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              if (!widget.prompt.canonical)
                TextButton(
                  onPressed: enabled
                      ? () => widget.store.answerClarify(
                          widget.prompt,
                          {},
                          cancel: true,
                        )
                      : null,
                  child: const Text('Cancelar perguntas'),
                ),
              FilledButton(
                onPressed: enabled
                    ? () => widget.store.answerClarify(
                        widget.prompt,
                        answers.map((key, c) => MapEntry(key, c.text)),
                      )
                    : null,
                child: const Text('Responder'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
