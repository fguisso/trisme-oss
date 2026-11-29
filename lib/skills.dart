import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'gateway.dart';
import 'models.dart';

String skillId(Json skill) =>
    '${skill['load_name'] ?? skill['name'] ?? ''}'.trim();
String skillLabel(Json skill) =>
    '${skill['display_name'] ?? skill['name'] ?? skillId(skill)}';
List<Json> eligibleSkills(List<Json> catalog, String profile) {
  final seen = <String>{};
  return catalog
      .where(
        (s) =>
            skillId(s).isNotEmpty &&
            s['enabled'] == true &&
            s['archived'] != true &&
            s['exists'] != false &&
            (s['profile'] == null || s['profile'] == profile) &&
            seen.add(skillId(s)),
      )
      .toList();
}

/// Every async response is bound to the connection/profile that requested it.
class SkillCatalog extends ChangeNotifier {
  final ChatStore store;
  HermesGateway? _gateway;
  String? _scope;
  int _revision = -1, _request = 0;
  bool _connected = false, _disposed = false;
  List<Json> items = [];
  bool loading = false;
  String? error;
  SkillCatalog(this.store) {
    store.addListener(_sync);
    _sync();
  }
  void _sync() {
    if (_gateway == store.gateway &&
        _scope == store.settings?.scope &&
        _revision == store.skillsRevision &&
        _connected == store.connected) {
      return;
    }
    _gateway = store.gateway;
    _scope = store.settings?.scope;
    _revision = store.skillsRevision;
    _connected = store.connected;
    items = [];
    reload();
  }

  void invalidatePeers() {
    _revision = store.skillsRevision + 1;
    store.invalidateSkills();
  }

  Future<void> reload({bool preserveOnError = false}) async {
    final request = ++_request;
    final g = store.gateway, settings = store.settings;
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (!store.connected || g == null || settings == null) {
        throw GatewayFailure('Conecte ao Hermes para consultar as skills.');
      }
      final data = await g.request(
        'GET',
        '/api/skills',
        query: {'profile': settings.profile},
      );
      if (_disposed ||
          request != _request ||
          store.gateway != g ||
          store.settings?.scope != settings.scope) {
        return;
      }
      items = [
        for (final raw
            in data['items'] as List? ?? data['skills'] as List? ?? [])
          if (skillId(object(raw)).isNotEmpty) object(raw),
      ];
    } catch (_) {
      if (_disposed || request != _request) return;
      if (!preserveOnError) items = [];
      error = store.connected
          ? 'Não foi possível consultar as skills. Tente novamente.'
          : 'Sem conexão. Reconecte ao Hermes e tente novamente.';
    } finally {
      if (!_disposed && request == _request) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    store.removeListener(_sync);
    super.dispose();
  }
}

Future<Json?> pickSkill(BuildContext context, ChatStore store) =>
    showModalBottomSheet<Json>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: SkillList(store: store, select: true),
      ),
    );

class SkillsScreen extends StatelessWidget {
  final ChatStore store;
  const SkillsScreen({super.key, required this.store});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Skills')),
    body: SkillList(store: store),
  );
}

class SkillList extends StatefulWidget {
  final ChatStore store;
  final bool select;
  const SkillList({super.key, required this.store, this.select = false});
  @override
  State<SkillList> createState() => _SkillListState();
}

class _SkillListState extends State<SkillList> {
  late final catalog = SkillCatalog(widget.store);
  String query = '';
  bool updating = false;
  String? mutationError;
  String? mutationScope;
  @override
  void dispose() {
    catalog.dispose();
    super.dispose();
  }

  Future<void> _toggle(Json skill, bool value) async {
    final s = widget.store,
        g = widget.store.gateway,
        settings = widget.store.settings;
    if (g == null || settings == null || !s.connected || updating) return;
    setState(() {
      updating = true;
      mutationScope = settings.scope;
      mutationError = null;
    });
    try {
      await g.request(
        'PUT',
        '/api/skills/toggle',
        body: {
          'name': skillId(skill),
          'enabled': value,
          'profile': settings.profile,
        },
      );
      if (!mounted || s.gateway != g || s.settings?.scope != settings.scope) {
        return;
      }
      await catalog.reload(preserveOnError: true);
      if (!mounted || s.gateway != g || s.settings?.scope != settings.scope) {
        return;
      }
      if (catalog.error != null ||
          !catalog.items.any(
            (row) => skillId(row) == skillId(skill) && row['enabled'] == value,
          )) {
        throw GatewayFailure('A alteração não foi confirmada.');
      }
    } catch (_) {
      if (mounted && s.gateway == g && s.settings?.scope == settings.scope) {
        setState(
          () => mutationError = 'Não foi possível confirmar a alteração. Atualize a lista e tente novamente.',
        );
      }
    } finally {
      if (mounted) catalog.invalidatePeers();
      if (mounted) setState(() => updating = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: catalog,
    builder: (context, _) {
      final s = widget.store;
      final rows =
          (widget.select
                  ? eligibleSkills(catalog.items, s.settings?.profile ?? '')
                  : catalog.items)
              .where(
                (row) =>
                    '${skillLabel(row)} ${skillId(row)} ${row['description'] ?? ''}'
                        .toLowerCase()
                        .contains(query.toLowerCase()),
              )
              .toList();
      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.select ? 'Escolher skill' : 'Skills instaladas'} · Perfil: ${s.settings?.profile ?? '-'}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Atualizar catálogo',
                        onPressed: catalog.loading || updating
                            ? null
                            : catalog.reload,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    key: const Key('skill_search'),
                    onChanged: (value) => setState(() => query = value),
                    decoration: const InputDecoration(
                      labelText: 'Buscar skills',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                if (catalog.loading || updating)
                  const LinearProgressIndicator(),
                if (mutationError != null && mutationScope == s.settings?.scope)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(mutationError!),
                  ),
                if (catalog.error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text(catalog.error!),
                        TextButton(
                          onPressed: catalog.reload,
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    ),
                  ),
                if (!catalog.loading && catalog.error == null && rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Nenhuma skill disponível para esta busca ou perfil.',
                    ),
                  ),
              ],
            ),
          ),
          SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final row = rows[i];
              return ListTile(
                title: Text(skillLabel(row)),
                subtitle: Text(
                  '${row['description'] ?? 'Sem descrição'}\n${skillId(row)}${widget.select ? '' : '\n${row['enabled'] == true ? 'Habilitada' : 'Desabilitada'} · ${_provenance(row)}'}',
                ),
                isThreeLine: false,
                trailing: widget.select
                    ? const Icon(Icons.add_comment_outlined)
                    : Semantics(
                        label:
                            "${row['enabled'] == true ? 'Desabilitar' : 'Habilitar'} ${skillLabel(row)} no perfil ${s.settings?.profile}",
                        child: Switch(
                          value: row['enabled'] == true,
                          onChanged: !s.connected || catalog.loading || updating
                              ? null
                              : (value) => _toggle(row, value),
                        ),
                      ),
                onTap: !s.connected || catalog.loading || updating
                    ? null
                    : () async {
                        if (widget.select) {
                          if (s.active == null || s.canWrite) {
                            Navigator.pop(context, row);
                          }
                        } else {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SkillEditor(store: s, skill: row),
                            ),
                          );
                          if (mounted) await catalog.reload();
                        }
                      },
              );
            },
          ),
        ],
      );
    },
  );
}

String _provenance(Json s) => switch (s['provenance']) {
  'agent' => 'Local / agente',
  'bundled' => 'Incluída no Hermes',
  'hub' => 'Catálogo externo',
  'external' => 'Diretório externo',
  _ => 'Origem não informada',
};
bool _editable(Json s) =>
    s['editable'] != false &&
    s['read_only'] != true &&
    s['locked'] != true &&
    !['bundled', 'hub'].contains(s['provenance']);

class SkillEditor extends StatefulWidget {
  final ChatStore store;
  final Json skill;
  const SkillEditor({super.key, required this.store, required this.skill});
  @override
  State<SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends State<SkillEditor> {
  final text = TextEditingController();
  late final gateway = widget.store.gateway;
  late final settings = widget.store.settings;
  String original = '';
  bool loading = true, saving = false, leaving = false;
  String? error, notice;
  bool get current =>
      widget.store.connected &&
      widget.store.gateway == gateway &&
      widget.store.settings?.scope == settings?.scope;
  bool get dirty => text.text != original;
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_changed);
    _load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_changed);
    text.dispose();
    super.dispose();
  }

  Future<String> _read() async {
    if (!current || gateway == null) throw GatewayFailure('Conexão alterada.');
    final data = await gateway!.request(
      'GET',
      '/api/skills/content',
      query: {'name': skillId(widget.skill), 'profile': settings!.profile},
    );
    if (!current || data['content'] is! String) {
      throw GatewayFailure('Conteúdo não confirmado.');
    }
    return data['content'];
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final value = await _read();
      if (mounted) {
        original = value;
        text.text = value;
      }
    } catch (_) {
      if (mounted) error = 'Não foi possível ler esta skill. Confira a conexão e as permissões.';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _save() async {
    if (!current || saving || !dirty || text.text.trim().isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Substituir o SKILL.md inteiro?'),
        content: Text(
          'Salvar todas as alterações de ${skillId(widget.skill)} no perfil ${settings!.profile}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar conteúdo completo'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !current) return;
    final draft = text.text;
    setState(() {
      saving = true;
      error = null;
      notice = null;
    });
    try {
      await gateway!.request(
        'PUT',
        '/api/skills/content',
        body: {
          'name': skillId(widget.skill),
          'content': draft,
          'profile': settings!.profile,
        },
      );
      final saved = await _read();
      if (saved != draft) throw GatewayFailure('Conteúdo diferente.');
      if (mounted) {
        original = saved;
        notice = 'Conteúdo salvo e conferido no Hermes.';
      }
    } catch (_) {
      if (mounted) error = 'O salvamento não foi confirmado. Seu rascunho foi preservado. Confira as permissões e tente novamente.';
    } finally {
      widget.store.invalidateSkills();
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _leave() async {
    if (saving) return;
    final discard =
        !dirty ||
        await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Descartar alterações?'),
                content: const Text('Há alterações que não foram salvas.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Continuar editando'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Descartar'),
                  ),
                ],
              ),
            ) ==
            true;
    if (discard && mounted) {
      setState(() => leaving = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: leaving || !dirty && !saving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leave();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Editar skill')),
      body: LayoutBuilder(
        builder: (context, bounds) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${skillId(widget.skill)} · Perfil: ${settings?.profile ?? '-'}',
              ),
              const SizedBox(height: 8),
              Text(
                _editable(widget.skill)
                    ? 'O salvamento substitui todo o SKILL.md. A permissão é validada pelo Hermes.'
                    : 'Conteúdo somente leitura: esta origem ou permissão não permite edição.',
              ),
              if (!current)
                const Text(
                  'Conexão ou perfil alterado. O rascunho permanece nesta tela; volte ao perfil original para salvar.',
                ),
              if (loading || saving) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (error != null && original.isEmpty && !dirty)
                TextButton(
                  onPressed: _load,
                  child: const Text('Tentar leitura novamente'),
                ),
              if (notice != null) Text(notice!),
              const SizedBox(height: 12),
              SizedBox(
                height: (bounds.maxHeight * .58).clamp(240.0, 600.0),
                child: TextField(
                  key: const Key('skill_content'),
                  controller: text,
                  readOnly:
                      loading ||
                      saving ||
                      !current ||
                      !_editable(widget.skill) ||
                      original.isEmpty,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  onChanged: (_) => setState(() {
                    notice = null;
                  }),
                  decoration: const InputDecoration(
                    labelText: 'Conteúdo completo do SKILL.md',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SafeArea(
                top: false,
                child: FilledButton(
                  onPressed:
                      !loading &&
                          !saving &&
                          current &&
                          _editable(widget.skill) &&
                          dirty &&
                          text.text.trim().isNotEmpty &&
                          original.isNotEmpty
                      ? _save
                      : null,
                  child: const Text('Salvar SKILL.md inteiro'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
