import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'models.dart';

class ModelEffortSheet extends StatefulWidget {
  final ChatStore store;
  const ModelEffortSheet({super.key, required this.store});
  @override
  State<ModelEffortSheet> createState() => _ModelEffortSheetState();
}

class _ModelEffortSheetState extends State<ModelEffortSheet> {
  late final conversation = widget.store.active;
  List<Json> options = [];
  bool loading = true;
  bool saving = false;
  String? error;
  final modelAnchor = GlobalKey();
  final effortAnchor = GlobalKey();
  static const efforts = {
    'none': 'Desativado',
    'minimal': 'Mínimo',
    'low': 'Baixo',
    'medium': 'Médio',
    'high': 'Alto',
    'xhigh': 'Muito alto',
    'max': 'Máximo',
    'ultra': 'Ultra',
  };
  bool get enabled =>
      !loading &&
      !saving &&
      widget.store.active == conversation &&
      widget.store.canConfigure &&
      conversation?.running != true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
    widget.store.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      // Resume reconciles the effective session model/provider/effort, including
      // changes made by another client. It preserves drafts and control identity.
      if (conversation != null &&
          widget.store.connected &&
          conversation!.owned &&
          !(conversation!.pendingSession && conversation!.attached)) {
        await widget.store.open(conversation!);
        if (!conversation!.attached) {
          throw StateError('Conversa não vinculada.');
        }
      }
      final loaded = await widget.store.modelOptions();
      if (mounted && widget.store.active == conversation) {
        setState(() => options = loaded);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível atualizar os modelos. O valor atual continua abaixo.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _apply(Future<void> Function() action) async {
    if (!enabled) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _model(Json option) async {
    var applied = true;
    await _apply(() async {
      applied = await widget.store.selectModel(option);
    });
    if (applied || !mounted || widget.store.active != conversation) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmar troca de modelo?'),
        content: Text(
          'Usar ${option['model']} pode alterar o custo das próximas respostas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Usar modelo'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted && widget.store.active == conversation) {
      await _apply(() async {
        await widget.store.selectModel(option, confirmed: true);
      });
    }
  }

  Future<String?> _menu(
    GlobalKey anchor,
    List<PopupMenuEntry<String>> entries,
  ) async {
    final box = anchor.currentContext!.findRenderObject() as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final top = box.localToGlobal(Offset.zero, ancestor: overlay);
    // Anchor the menu's bottom above the row; showMenu clamps to safe bounds.
    final rect = Rect.fromLTWH(
      top.dx,
      (top.dy - 320).clamp(8, overlay.size.height),
      box.size.width,
      0,
    );
    return showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .5,
        maxWidth: (overlay.size.width - 32).clamp(48, 420),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      items: entries,
    );
  }

  Future<void> _pickModel() async {
    final id = await _menu(modelAnchor, [
      for (final (i, option) in options.indexed)
        PopupMenuItem(
          value: '$i',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${option['model']}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text('${option['provider_name'] ?? option['provider']}'),
            trailing:
                conversation?.model == option['model'] &&
                    conversation?.provider == option['provider']
                ? const Icon(Icons.check)
                : null,
          ),
        ),
    ]);
    if (id != null && mounted && enabled) await _model(options[int.parse(id)]);
  }

  Future<void> _pickEffort() async {
    final id = await _menu(effortAnchor, [
      for (final entry in efforts.entries)
        PopupMenuItem(
          value: entry.key,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(entry.value),
            trailing: conversation?.effort == entry.key
                ? const Icon(Icons.check)
                : null,
          ),
        ),
    ]);
    if (id != null && mounted) {
      await _apply(() => widget.store.selectEffort(id));
    }
  }

  Widget _row(GlobalKey key, String label, String value, VoidCallback? tap) =>
      ListTile(
        key: key,
        title: Row(
          children: [
            Flexible(flex: 2, child: Text(label)),
            const SizedBox(width: 16),
            Expanded(
              flex: 3,
              child: Tooltip(
                message: value,
                child: Text(
                  value,
                  textAlign: TextAlign.right,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          ],
        ),
        trailing: const Icon(Icons.unfold_more_rounded),
        onTap: tap,
      );
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (conversation?.modelNeedsConfirmation == true)
            const Text(
              'Confirme novamente a escolha do modelo para liberar o envio.',
            ),
          if (loading || saving) const LinearProgressIndicator(),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (error != null && !loading && !saving)
            TextButton(onPressed: _load, child: const Text('Tentar novamente')),
          Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              children: [
                _row(
                  modelAnchor,
                  'Modelo',
                  '${conversation?.model ?? 'Não informado'}${conversation?.provider == null ? '' : ' · ${conversation!.provider}'}',
                  enabled && options.isNotEmpty ? _pickModel : null,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                  effortAnchor,
                  'Esforço',
                  efforts[conversation?.effort] ?? 'Conforme o perfil',
                  enabled ? _pickEffort : null,
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Somente nesta conversa. O modelo pode limitar o esforço solicitado. A restauração do modelo padrão não está disponível nesta conexão.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Concluir'),
          ),
        ],
      ),
    ),
  );
}
