import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'models.dart';

class ApprovalCard extends StatelessWidget {
  final ChatStore store;
  final Approval approval;
  const ApprovalCard({super.key, required this.store, required this.approval});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final enabled =
        store.connected &&
        store.approvals.contains(approval) &&
        store.conversations.any(
          (c) => c.id == approval.sessionId && c.owned && c.attached,
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: const EdgeInsets.all(16),
      constraints: BoxConstraints(maxHeight: available * .4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'O Hermes precisa da sua aprovação',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SelectableText(
              '${approval.params['description'] ?? approval.params['command'] ?? 'Ação solicitada'}',
              style: const TextStyle(fontSize: 13),
            ),
            if (approval.params['description'] != null &&
                approval.params['command'] != null)
              SelectableText(
                '${approval.params['command']}',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              children: [
                if (approval.choices.contains('deny'))
                  OutlinedButton(
                    onPressed: enabled
                        ? () => store.answer(approval, false)
                        : null,
                    child: const Text('Recusar'),
                  ),
                if (approval.choices.contains('session'))
                  OutlinedButton(
                    onPressed: enabled
                        ? () => store.answerChoice(approval, 'session')
                        : null,
                    child: const Text('Permitir para esta sessão'),
                  ),
                if (approval.choices.contains('once'))
                  FilledButton(
                    onPressed: enabled
                        ? () => store.answer(approval, true)
                        : null,
                    child: const Text('Permitir uma vez'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
