import 'package:flutter/material.dart';

import 'models.dart';

enum CronState {
  active,
  executionFailed,
  deliveryFailed,
  paused,
  completed,
  unknown,
  neverRun,
}

CronState cronState(Json job) {
  final state = '${job['state'] ?? ''}'.toLowerCase();
  final status = '${job['last_status'] ?? ''}'.toLowerCase();
  bool has(String key) =>
      job[key] is String && (job[key] as String).trim().isNotEmpty;
  if (state == 'paused') return CronState.paused;
  if (state == 'completed') return CronState.completed;
  if (job['enabled'] == false) return CronState.paused;
  if (job['enabled'] != true) return CronState.unknown;
  if (has('last_delivery_error') || status == 'delivery_failed') {
    return CronState.deliveryFailed;
  }
  if (has('last_error') || ['failed', 'error', 'failure'].contains(status)) {
    return CronState.executionFailed;
  }
  if (job['last_run_at'] == null && status.isEmpty) return CronState.neverRun;
  if (status.isNotEmpty &&
      !['success', 'ok', 'completed', 'delivered'].contains(status)) {
    return CronState.unknown;
  }
  return CronState.active;
}

String cronLabel(CronState state) => switch (state) {
  CronState.active => 'Ativo',
  CronState.neverRun => 'Ativo · ainda sem execução',
  CronState.executionFailed => 'Problema · Falha na última execução',
  CronState.deliveryFailed => 'Problema · Falha na entrega',
  CronState.paused => 'Pausado',
  CronState.completed => 'Concluído',
  CronState.unknown => 'Estado não confirmado',
};

class CronStatusIcon extends StatelessWidget {
  final CronState state;
  const CronStatusIcon({super.key, required this.state});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, color) = switch (state) {
      CronState.active => (
        Icons.schedule,
        Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF78D99C)
            : const Color(0xFF16783D),
      ),
      CronState.executionFailed ||
      CronState.deliveryFailed => (Icons.error_outline, colors.error),
      CronState.paused => (Icons.pause_circle_outline, colors.onSurfaceVariant),
      CronState.completed => (Icons.task_alt, colors.onSurfaceVariant),
      _ => (Icons.schedule_outlined, colors.onSurfaceVariant),
    };
    return Icon(icon, color: color, semanticLabel: cronLabel(state));
  }
}
