import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'gateway.dart';
import 'models.dart';

class SessionYoloTile extends StatefulWidget {
  final ChatStore store;
  final Conversation conversation;
  const SessionYoloTile({
    super.key,
    required this.store,
    required this.conversation,
  });
  @override
  State<SessionYoloTile> createState() => _SessionYoloTileState();
}

class _SessionYoloTileState extends State<SessionYoloTile> {
  bool? value;
  bool busy = true;
  String? error;
  bool writeFailed = false;
  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final next = await widget.store.sessionYolo(widget.conversation);
      if (mounted) setState(() => value = next);
    } on GatewayFailure catch (failure) {
      if (mounted) {
        setState(
          () => error = [401, 403].contains(failure.code)
              ? 'O gateway negou acesso ao YOLO nesta sessão'
              : 'O gateway ainda não informou o estado do YOLO nesta sessão',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível consultar o Hermes');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _toggle(bool next) async {
    if (next) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ativar YOLO nesta sessão?'),
          content: const Text(
            'Aprovações rotineiras de comandos serão dispensadas somente nesta conversa. Negações explícitas e aprovações obrigatórias do Hermes continuam valendo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Ativar YOLO'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    setState(() {
      busy = true;
      error = null;
      writeFailed = false;
    });
    try {
      final actual = await widget.store.sessionYolo(
        widget.conversation,
        value: next,
      );
      if (mounted) setState(() => value = actual);
    } catch (_) {
      if (mounted) {
        setState(() {
          writeFailed = true;
          error = 'Não foi possível confirmar a alteração. Reabra o menu para consultar.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final c = widget.conversation;
      final current =
          value ?? (store.gateway?.canonical == false ? c.yolo : null);
      final enabled = c.approvalsOff || current == true;
      final available =
          store.connected && c.attached && c.owned && store.active == c;
      return ListTile(
        leading: const Icon(Icons.bolt_outlined),
        title: const Text('YOLO nesta sessão'),
        subtitle: Text(
          c.approvalsOff
              ? 'Aprovações desativadas no perfil do Hermes'
              : writeFailed || current == null && error != null
              ? error!
              : busy
              ? 'Consultando…'
              : enabled
              ? 'Ativado'
              : 'Desativado',
        ),
        trailing: Switch(
          value: enabled,
          onChanged:
              available &&
                  !busy &&
                  !writeFailed &&
                  !c.approvalsOff &&
                  current != null
              ? _toggle
              : null,
        ),
      );
    },
  );
}
