import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_state.dart';
import 'chat_store.dart';
import 'field_label.dart';
import 'status_motion.dart';
import 'cron_status.dart';
import 'models.dart';

class SessionSearchScreen extends ConsumerStatefulWidget {
  const SessionSearchScreen({super.key});
  @override
  ConsumerState<SessionSearchScreen> createState() => _SessionSearchState();
}

class _SessionSearchState extends ConsumerState<SessionSearchScreen> {
  final controller = TextEditingController();
  Timer? debounce;
  int revision = 0;
  String? source;
  String? error;
  bool loading = false;
  List<Conversation> results = [];
  final Map<String, String> lineageRoots = {};
  @override
  void dispose() {
    debounce?.cancel();
    controller.dispose();
    revision++;
    super.dispose();
  }

  void _changed() {
    debounce?.cancel();
    revision++;
    debounce = Timer(const Duration(milliseconds: 350), _search);
    setState(() {
      error = null;
      loading = controller.text.trim().isNotEmpty;
    });
  }

  Future<void> _search() async {
    final current = ++revision;
    final store = ref.read(chatStoreProvider);
    final text = controller.text.trim();
    if (text.isEmpty) {
      setState(() {
        lineageRoots.clear();
        results = [];
        loading = false;
      });
      return;
    }
    try {
      if (!store.connected) {
        throw StateError('Conecte ao Hermes para buscar no histórico.');
      }
      final data = await store.gateway!.request(
        'GET',
        '/api/sessions/search',
        query: {'q': text, 'limit': '100', 'source': ?source},
      );
      if (!mounted || revision != current) return;
      setState(() {
        lineageRoots.clear();
        for (final raw
            in (data['results'] ?? data['sessions']) as List? ?? []) {
          final row = object(raw);
          if (row['lineage_root'] is String) {
            lineageRoots['${row['id'] ?? row['session_id']}'] =
                row['lineage_root'];
          }
        }
        results = [
          for (final row
              in (data['results'] ?? data['sessions']) as List? ?? [])
            Conversation.fromJson(object(row)),
        ];
        loading = false;
      });
    } catch (e) {
      if (mounted && current == revision) {
        setState(() {
          error = '$e';
          loading = false;
        });
      }
    }
  }

  Future<void> _open(Conversation found) async {
    final store = ref.read(chatStoreProvider);
    final existing = store.conversations
        .where(
          (c) =>
              c.id == found.id ||
              c.historyId == found.id ||
              c.id == lineageRoots[found.id],
        )
        .firstOrNull;
    final c = existing ?? found;
    if (existing != null && c.id != found.id) c.resolvedId = found.id;
    if (existing == null) store.conversations.add(c);
    Navigator.pop(context);
    await store.open(c);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(chatRevisionProvider);
    final store = ref.read(chatStoreProvider);
    final sources = {
      for (final c in store.conversations) c.source,
      'gui',
      'telegram',
      'tui',
      'api',
      'whatsapp',
    }.toList()..sort();
    final rows = controller.text.trim().isEmpty
        ? store.conversations
              .where((c) => source == null || c.source == source)
              .toList()
        : results;
    return Scaffold(
      appBar: AppBar(title: const Text('Buscar conversas')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: TextField(
              key: const Key('session_search_input'),
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              onChanged: (_) => _changed(),
              decoration: InputDecoration(
                hintText: 'Título, mensagem ou ID da sessão',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: 'Limpar busca',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    controller.clear();
                    _changed();
                  },
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: DropdownButtonFormField<String>(
              initialValue: source ?? '',
              decoration: const InputDecoration(labelText: 'Origem'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('Todas as origens'),
                ),
                for (final s in sources)
                  DropdownMenuItem(value: s, child: Text(s)),
              ],
              onChanged: (value) {
                setState(() => source = value == '' ? null : value);
                _changed();
              },
            ),
          ),
          if (loading) const LinearProgressIndicator(),
          if (error != null) _Failure(error!, _search),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                controller.text.trim().isEmpty
                    ? 'Sessões carregadas · busque para consultar todo o histórico'
                    : '${rows.length} resultados${rows.length == 100 ? ' · refine a busca para ver mais' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          Expanded(
            child: rows.isEmpty && !loading
                ? const Center(child: Text('Nenhuma conversa encontrada.'))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (ctx, index) {
                      final c = rows[index];
                      return ListTile(
                        leading: const Icon(Icons.chat_bubble_outline),
                        title: Text(
                          c.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${c.source} · ${c.messageCount} mensagens${c.archived ? ' · arquivada' : ''}',
                        ),
                        onTap: () => _open(c),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class CronsScreen extends ConsumerStatefulWidget {
  const CronsScreen({super.key});
  @override
  ConsumerState<CronsScreen> createState() => _CronsState();
}

class _CronsState extends ConsumerState<CronsScreen> {
  late Future<Json> future = _load();
  Future<Json> _load() async {
    final gateway = ref.read(chatStoreProvider).gateway;
    if (gateway == null) {
      throw StateError('Conecte ao Hermes para consultar os crons.');
    }
    try {
      return await gateway.request(
        'GET',
        '/api/cron/jobs',
        query: {'profile': 'all'},
      );
    } catch (e) {
      return {'_load_error': '$e'};
    }
  }

  void _refresh() => setState(() {
    future = _load();
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Crons'),
      actions: [
        IconButton(
          tooltip: 'Atualizar crons',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<Json>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _Failure('${snapshot.error}', _refresh);
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data!['_load_error'] != null) {
          return _Failure('${snapshot.data!['_load_error']}', _refresh);
        }
        final jobs = [
          for (final row in snapshot.data!['items'] as List? ?? []) object(row),
        ];
        if (jobs.isEmpty) {
          return const Center(child: Text('Nenhum cron cadastrado.'));
        }
        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: jobs.length,
          separatorBuilder: (_, _) => const Divider(indent: 72),
          itemBuilder: (ctx, index) {
            final job = jobs[index];
            final status = cronState(job);
            return ListTile(
              leading: CronStatusIcon(state: status),
              title: Text('${job['name'] ?? job['id']}'),
              subtitle: Text(
                '${job['schedule_display'] ?? object(job['schedule'])['display'] ?? ''}\n${job['profile_name'] ?? job['profile'] ?? 'default'} · ${cronLabel(status)}',
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CronEditor(
                      job: job,
                      store: ref.read(chatStoreProvider),
                    ),
                  ),
                );
                if (mounted) _refresh();
              },
            );
          },
        );
      },
    ),
  );
}

class CronEditor extends StatefulWidget {
  final Json job;
  final ChatStore store;
  const CronEditor({super.key, required this.job, required this.store});
  @override
  State<CronEditor> createState() => _CronEditorState();
}

class _CronEditorState extends State<CronEditor> {
  final form = GlobalKey<FormState>();
  final fields = <String, TextEditingController>{};
  late bool enabled = widget.job['enabled'] == true;
  late bool noAgent = widget.job['no_agent'] == true;
  bool saving = false;
  String? error;
  static const labels = {
    'name': 'Nome',
    'prompt': 'Instruções',
    'schedule': 'Agendamento',
    'deliver': 'Destino de entrega',
    'model': 'Modelo',
    'provider': 'Provedor',
    'base_url': 'URL do provedor',
    'script': 'Script',
    'skills': 'Skills (separadas por vírgula)',
    'workdir': 'Diretório de trabalho',
    'context_from': 'Contexto de sessões (IDs separados por vírgula)',
    'enabled_toolsets': 'Ferramentas (separadas por vírgula)',
    'repeat': 'Quantidade de execuções (vazio = sem limite)',
  };
  late final Map<String, String> original;
  @override
  void initState() {
    super.initState();
    original = {for (final key in labels.keys) key: _initial(key)};
    for (final entry in original.entries) {
      fields[entry.key] = TextEditingController(text: entry.value);
    }
  }

  String _initial(String key) {
    final j = widget.job;
    if (key == 'schedule') {
      final s = object(j['schedule']);
      return '${s['expr'] ?? s['run_at'] ?? s['display'] ?? j['schedule_display'] ?? ''}';
    }
    if (key == 'repeat') return '${object(j['repeat'])['times'] ?? ''}';
    final v = j[key];
    return v is List ? v.join(', ') : '${v ?? ''}';
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final updates = <String, dynamic>{};
      for (final entry in fields.entries) {
        final value = entry.value.text;
        if (value == original[entry.key]) continue;
        if ([
              'context_from',
              'enabled_toolsets',
              'model',
              'provider',
              'base_url',
              'script',
              'workdir',
            ].contains(entry.key) &&
            value.trim().isEmpty) {
          updates[entry.key] = null;
          continue;
        }
        updates[entry.key] = switch (entry.key) {
          'skills' || 'context_from' || 'enabled_toolsets' =>
            value
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList(),
          'repeat' => value.trim().isEmpty ? null : int.parse(value.trim()),
          _ => value,
        };
      }
      if (noAgent != (widget.job['no_agent'] == true)) {
        updates['no_agent'] = noAgent;
      }
      final path =
          '/api/cron/jobs/${Uri.encodeComponent('${widget.job['id']}')}';
      final query = {'profile': '${widget.job['profile'] ?? 'default'}'};
      if (updates.isNotEmpty) {
        await widget.store.gateway!.request(
          'PUT',
          path,
          body: {'updates': updates},
          query: query,
        );
      }
      if (enabled != (widget.job['enabled'] == true)) {
        await widget.store.gateway!.request(
          'POST',
          '$path/${enabled ? 'resume' : 'pause'}',
          query: query,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      // A pause request can fail after an edit committed: refresh before retrying
      // instead of suggesting that the entire save was rolled back.
      if (mounted) {
        setState(
          () => error =
              'Não foi possível concluir. Atualize a lista para conferir o estado no servidor. $e',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _field(String key, {int lines = 1}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: FieldLabel(
      label: labels[key]!,
      child: TextFormField(
        key: ValueKey('cron_$key'),
        controller: fields[key],
        minLines: lines,
        maxLines: lines == 1 ? 1 : 10,
        enabled: !saving,
        decoration: InputDecoration(
          helperText: key == 'schedule'
              ? 'Expressão cron, intervalo (ex.: every 2h) ou data. Fuso do Hermes.'
              : null,
          helperMaxLines: 3,
        ),
        validator: (v) {
          if (key == 'schedule' && (v ?? '').trim().isEmpty) {
            return 'Informe o agendamento.';
          }
          if (key == 'repeat' &&
              v!.trim().isNotEmpty &&
              (int.tryParse(v.trim()) == null || int.parse(v.trim()) < 1)) {
            return 'Use um número inteiro positivo.';
          }
          return null;
        },
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Editar cron')),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Perfil: ${widget.job['profile_name'] ?? widget.job['profile'] ?? 'default'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ativo'),
            value: enabled,
            onChanged: saving ? null : (v) => setState(() => enabled = v),
          ),
          _field('name'),
          _field('prompt', lines: 4),
          _field('schedule'),
          _field('deliver'),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Configuração avançada'),
            children: [
              for (final key in [
                'model',
                'provider',
                'base_url',
                'script',
                'skills',
                'workdir',
                'context_from',
                'enabled_toolsets',
                'repeat',
              ])
                _field(key, lines: key == 'script' ? 3 : 1),
              SwitchListTile(
                title: const Text('Executar somente script'),
                subtitle: const Text('Não iniciar o agente'),
                value: noAgent,
                onChanged: saving ? null : (v) => setState(() => noAgent = v),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (widget.job['next_run_at'] != null)
            Text('Próxima execução: ${widget.job['next_run_at']}'),
          if (widget.job['last_status'] != null)
            Text('Último resultado: ${widget.job['last_status']}'),
          if (widget.job['last_error'] != null)
            const Text(
              'A última execução apresentou uma falha. Consulte os detalhes no servidor.',
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: saving ? null : _save,
            child: Text(saving ? 'Salvando…' : 'Salvar alterações'),
          ),
        ],
      ),
    ),
  );
}

class ServiceScreen extends ConsumerStatefulWidget {
  final String section;
  const ServiceScreen({super.key, required this.section});
  @override
  ConsumerState<ServiceScreen> createState() => _ServiceState();
}

class _ServiceState extends ConsumerState<ServiceScreen> {
  late Future<Json> future = _load();
  final Map<String, String> probes = {};
  final Set<String> testing = {};
  String get title => switch (widget.section) {
    'mcp' => 'MCP',
    'channels' => 'Channels',
    _ => 'System',
  };
  Future<Json> _load() async {
    final gateway = ref.read(chatStoreProvider).gateway;
    if (gateway == null) {
      throw StateError('Conecte ao Hermes para consultar $title.');
    }
    try {
      return await gateway.request('GET', switch (widget.section) {
        'mcp' => '/api/mcp/servers',
        'channels' => '/api/messaging/platforms',
        _ => '/api/system/stats',
      });
    } catch (e) {
      return {'_load_error': '$e'};
    }
  }

  void _refresh() => setState(() {
    probes.clear();
    future = _load();
  });
  Future<void> _probe(String name) async {
    setState(() => testing.add(name));
    try {
      final result = await ref
          .read(chatStoreProvider)
          .gateway!
          .request(
            'POST',
            '/api/mcp/servers/${Uri.encodeComponent(name)}/test',
          );
      if (mounted) {
        setState(
          () => probes[name] = result['ok'] == true || result['success'] == true
              ? 'Conectado · ${result['tool_count'] ?? (result['tools'] as List?)?.length ?? 0} ferramentas'
              : '${result['error'] ?? result['message'] ?? 'Não foi possível confirmar a conexão.'}',
        );
      }
    } catch (e) {
      if (mounted) setState(() => probes[name] = '$e');
    } finally {
      if (mounted) setState(() => testing.remove(name));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title),
      actions: [
        IconButton(
          tooltip: 'Atualizar',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<Json>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _Failure('${snapshot.error}', _refresh);
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        if (data['_load_error'] != null) {
          return _Failure('${data['_load_error']}', _refresh);
        }
        if (widget.section == 'mcp') {
          final servers = [
            for (final row in data['servers'] as List? ?? []) object(row),
          ];
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Servidores do perfil ${ref.read(chatStoreProvider).settings?.profile ?? 'default'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (servers.isEmpty)
                const ListTile(title: Text('Nenhum servidor MCP cadastrado.')),
              for (final server in servers)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  leading: const Icon(Icons.hub_outlined),
                  title: Text('${server['name']}'),
                  subtitle: Text(
                    probes['${server['name']}'] ??
                        (server['enabled'] == false
                            ? 'Desativado'
                            : 'Configurado · conexão não verificada'),
                  ),
                  children: [
                    ListTile(
                      title: const Text('Transporte'),
                      subtitle: Text('${server['transport'] ?? '-'}'),
                    ),
                    ListTile(
                      title: const Text('Origem'),
                      subtitle: Text('${server['source'] ?? 'configuração'}'),
                    ),
                    if (server['enabled'] != false)
                      OutlinedButton(
                        onPressed: testing.contains('${server['name']}')
                            ? null
                            : () => _probe('${server['name']}'),
                        child: Text(
                          testing.contains('${server['name']}')
                              ? 'Verificando…'
                              : 'Verificar conexão',
                        ),
                      ),
                  ],
                ),
            ],
          );
        }
        if (widget.section == 'channels') {
          final platforms =
              [for (final row in data['platforms'] as List? ?? []) object(row)]
                ..sort(
                  (a, b) => (b['configured'] == true ? 1 : 0).compareTo(
                    a['configured'] == true ? 1 : 0,
                  ),
                );
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Canais do perfil ${ref.read(chatStoreProvider).settings?.profile ?? 'default'} · último estado consultado',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              for (final channel in platforms)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  leading: Icon(
                    channel['state'] == 'connected'
                        ? Icons.check_circle_outline
                        : Icons.forum_outlined,
                  ),
                  title: Text('${channel['name'] ?? channel['id']}'),
                  subtitle: channel['state'] == 'connected'
                      ? const ConnectedIndicator()
                      : Text(_channelState('${channel['state']}')),
                  children: [
                    ListTile(title: Text('${channel['description'] ?? ''}')),
                    ListTile(
                      title: const Text('Configuração'),
                      subtitle: Text(
                        channel['configured'] == true
                            ? 'Configurado'
                            : 'Não configurado',
                      ),
                    ),
                    ListTile(
                      title: const Text('Gateway'),
                      subtitle: Text(
                        channel['gateway_running'] == true
                            ? 'Em execução'
                            : 'Parado',
                      ),
                    ),
                    if (channel['error_message'] != null)
                      ListTile(
                        title: const Text('Erro'),
                        subtitle: Text('${channel['error_message']}'),
                      ),
                  ],
                ),
            ],
          );
        }
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final entry in {
              'hermes_version': 'Hermes',
              'hostname': 'Servidor',
              'os': 'Sistema operacional',
              'os_release': 'Versão do sistema',
              'arch': 'Arquitetura',
              'python_version': 'Python',
              'cpu_count': 'CPUs',
              'cpu_percent': 'CPU (%)',
            }.entries)
              if (data[entry.key] != null)
                ListTile(
                  title: Text(entry.value),
                  subtitle: Text('${data[entry.key]}'),
                ),
            for (final entry in {'memory': 'Memória', 'disk': 'Disco'}.entries)
              if (data[entry.key] is Map)
                ListTile(
                  title: Text(entry.value),
                  subtitle: Text(
                    '${object(data[entry.key])['percent'] ?? '-'}% em uso',
                  ),
                ),
            if (data['load_avg'] is List)
              ListTile(
                title: const Text('Carga média · 1 / 5 / 15 min'),
                subtitle: Text(
                  (data['load_avg'] as List)
                      .map((e) => (e as num).toStringAsFixed(2))
                      .join(' / '),
                ),
              ),
          ],
        );
      },
    ),
  );
}

String _channelState(String state) => switch (state) {
  'connected' => 'Conectado',
  'disabled' => 'Desativado',
  'not_configured' => 'Não configurado',
  'pending_restart' => 'Reinício pendente',
  'gateway_stopped' => 'Gateway parado',
  'startup_failed' => 'Falha ao iniciar',
  _ => state,
};

class _Failure extends StatelessWidget {
  final String message;
  final VoidCallback retry;
  const _Failure(this.message, this.retry);
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: retry,
            child: const Text('Tentar novamente'),
          ),
        ],
      ),
    ),
  );
}
