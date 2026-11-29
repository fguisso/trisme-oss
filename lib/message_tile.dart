import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'models.dart';
import 'status_motion.dart';
import 'tool_presentation.dart';
import 'visualize.dart';
import 'visualize_prompt.dart';

class UserMessageSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const UserMessageSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: dark ? colors.surfaceContainerHighest : const Color(0xFFEAF3FF),
        borderRadius: BorderRadius.circular(24),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 16,
          height: 1.5,
          color: dark ? colors.onSurface : const Color(0xFF2463C5),
        ),
        child: child,
      ),
    );
  }
}

class MessageTile extends StatefulWidget {
  final ChatMessage message;
  final String model;
  final bool activityLive;
  final bool activitySyncing;
  final Future<String> Function(VisualizeArtifact)? loadPreview;
  final Future<void> Function(String)? sendPreview;
  const MessageTile({
    super.key,
    required this.message,
    required this.model,
    this.activityLive = true,
    this.activitySyncing = false,
    this.loadPreview,
    this.sendPreview,
  });
  @override
  State<MessageTile> createState() => _MessageTileState();
}

class _MessageTileState extends State<MessageTile> {
  ChatMessage get message => widget.message;
  String get displayText => message.role == 'user'
      ? displayVisualizePrompt(message.text)
      : message.text;
  String get model => widget.model;
  bool copied = false;
  Timer? copyTimer;
  @override
  void dispose() {
    copyTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: displayText));
    if (!mounted) return;
    copyTimer?.cancel();
    setState(() => copied = true);
    copyTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => copied = false);
    });
  }

  void _share(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    SharePlus.instance.share(
      ShareParams(
        text: displayText,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _actions(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(message.role == 'user' ? 'Sua mensagem' : model),
            subtitle: message.timestamp == null
                ? null
                : Text(
                    TimeOfDay.fromDateTime(message.timestamp!).format(context),
                  ),
          ),
          ListTile(
            leading: const Icon(Icons.copy_outlined),
            title: const Text('Copiar mensagem'),
            onTap: () {
              Navigator.pop(ctx);
              _copy(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.ios_share_rounded),
            title: const Text('Compartilhar mensagem'),
            onTap: () {
              Navigator.pop(ctx);
              _share(context);
            },
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = message;
    final colors = Theme.of(context).colorScheme;
    final user = m.role == 'user';
    if (m.role == 'system') {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          m.text,
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      );
    }
    if (m.role == 'tool') {
      return ActivityGroup(
        activities: [
          {'name': m.name ?? 'Ferramenta', 'output': m.text, 'complete': true},
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: user ? 20 : 28, bottom: user ? 4 : 8),
      child: Column(
        crossAxisAlignment: user
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!user &&
              (m.activities.isNotEmpty ||
                  m.workStartedAt != null ||
                  m.streaming))
            ActivityGroup(
              activities: m.activities,
              startedAt: m.workStartedAt,
              endedAt: m.workEndedAt,
              streaming: m.streaming && widget.activityLive,
              syncing: m.streaming && widget.activitySyncing,
              unconfirmed: m.workUnconfirmed,
            ),
          if (m.text.isNotEmpty)
            if (user)
              GestureDetector(
                onLongPress: () => _actions(context),
                child: Semantics(
                  label: 'Sua mensagem',
                  hint: 'Toque e segure para copiar ou compartilhar',
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: 56,
                      minHeight: 48,
                      maxWidth: MediaQuery.sizeOf(context).width * .84,
                    ),
                    child: UserMessageSurface(child: Text(displayText)),
                  ),
                ),
              )
            else
              for (final part
                  in widget.loadPreview != null && !m.streaming
                      ? splitVisualizations(m.text)
                      : [(markdown: m.text, artifact: null)])
                if (part.artifact case final artifact?)
                  VisualizeInline(
                    artifact: artifact,
                    load: () => widget.loadPreview!(artifact),
                    onSend: widget.sendPreview,
                  )
                else if (part.markdown.isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    child: SafeMarkdown(data: part.markdown),
                  ),
          if (user && copied)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: Text(
                'Texto copiado',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ),
          if (!user && m.text.isNotEmpty && !m.streaming)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: copied ? 'Texto copiado' : 'Copiar resposta',
                    style: IconButton.styleFrom(
                      foregroundColor: colors.onSurfaceVariant,
                    ),
                    icon: Icon(
                      copied ? Icons.check_rounded : Icons.copy_outlined,
                      size: 19,
                    ),
                    onPressed: () => _copy(context),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class ActivityGroup extends StatefulWidget {
  final List<Json> activities;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final bool streaming;
  final bool syncing;
  final bool unconfirmed;
  const ActivityGroup({
    super.key,
    required this.activities,
    this.startedAt,
    this.endedAt,
    this.streaming = false,
    this.syncing = false,
    this.unconfirmed = false,
  });
  @override
  State<ActivityGroup> createState() => _ActivityGroupState();
}

class _ActivityGroupState extends State<ActivityGroup> {
  Timer? timer;
  bool expanded = false;
  @override
  void initState() {
    super.initState();
    _timer();
  }

  @override
  void didUpdateWidget(covariant ActivityGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    _timer();
  }

  void _timer() {
    timer?.cancel();
    if (widget.streaming) {
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final start = widget.startedAt;
    final seconds = start == null
        ? null
        : (widget.endedAt ?? DateTime.now())
              .difference(start)
              .inSeconds
              .clamp(0, 999999);
    final duration = seconds == null
        ? ''
        : seconds < 60
        ? '${seconds}s'
        : '${seconds ~/ 60}min ${seconds % 60}s';
    final label = widget.syncing
        ? 'Restabelecendo conexão…'
        : widget.unconfirmed
        ? 'Execução sem confirmação'
        : 'Trabalhou${duration.isEmpty ? '' : ' por $duration'}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => expanded = !expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Flexible(
                    child: widget.streaming
                        ? Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const ThinkingText(),
                              Text(
                                duration.isEmpty ? '…' : ' · $duration',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          )
                        : Text(
                            label,
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 14,
                            ),
                          ),
                  ),
                  Icon(
                    expanded ? Icons.keyboard_arrow_down : Icons.chevron_right,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            if (widget.activities.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  widget.syncing
                      ? 'Aguardando a retomada da conversa pelo Hermes.'
                      : widget.streaming
                      ? 'Aguardando resposta do Hermes…'
                      : 'Nenhuma etapa detalhada foi recebida.',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            for (final (index, activity) in widget.activities.indexed)
              _ActivityStep(
                key: ValueKey(
                  activity['tool_id'] ?? '${activity['kind']}-$index',
                ),
                activity: activity,
                live: widget.streaming,
                index: index,
              ),
          ],
        ],
      ),
    );
  }
}

class _ActivityStep extends StatelessWidget {
  final Json activity;
  final bool live;
  final int index;
  const _ActivityStep({
    super.key,
    required this.activity,
    required this.live,
    required this.index,
  });
  // Decorative local faces from Hermes' CLI repertoire, not gateway reasoning.
  static const faces = ['(◔_◔)', '(¬‿¬)', '(⊙_⊙)', '(¬_¬)'];
  Widget _block(BuildContext context, String label, String content) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          IconButton(
            tooltip: 'Copiar $label',
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: () => Clipboard.setData(ClipboardData(text: content)),
          ),
        ],
      ),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        constraints: const BoxConstraints(maxHeight: 360),
        child: SingleChildScrollView(
          child: SelectableText(
            content,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (activity['kind'] == 'commentary') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: SafeMarkdown(data: '${activity['text'] ?? ''}'),
      );
    }
    final tool = ToolPresentation(activity);
    final reasoning = activity['kind'] == 'reasoning';
    final progress = object(activity['progress']);
    final progressText = [
      if (progress['message'] != null) '${progress['message']}',
      if (progress['percent'] is num)
        '${(progress['percent'] as num).toStringAsFixed(0)}%',
    ].join(' · ');
    final title = reasoning ? 'Raciocínio' : tool.summary;
    final duration = activity['duration_s'];
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        leading: reasoning
            ? ExcludeSemantics(
                child: Tooltip(
                  message: 'Ilustração local inspirada no Hermes',
                  child: Text(
                    faces[index % faces.length],
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              )
            : Icon(
                tool.icon,
                size: 20,
                color: tool.failed ? colors.error : colors.onSurfaceVariant,
              ),
        title: Tooltip(
          message: title,
          child: live && tool.active
              ? ThinkingText(text: title, style: const TextStyle(fontSize: 13))
              : Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
        ),
        subtitle: Text(
          '${tool.status}${duration is num ? ' · ${duration.toStringAsFixed(1)}s' : ''}${progressText.isEmpty ? '' : ' · $progressText'}',
          style: TextStyle(
            color: tool.failed ? colors.error : colors.onSurfaceVariant,
          ),
        ),
        children: [
          if (tool.family == ToolFamily.terminal && tool.command != null)
            _block(context, 'Comando', tool.command!),
          if (tool.family == ToolFamily.edit && tool.diff != null)
            _block(context, 'Diff informado pelo Hermes', tool.diff!),
          if (tool.family == ToolFamily.delegate &&
              tool.result['task_id'] != null)
            SelectableText('Subagente: ${tool.result['task_id']}'),
          if (tool.family == ToolFamily.skills &&
              tool.result['description'] is String)
            SelectableText(tool.result['description']),
          _block(
            context,
            reasoning ? 'Raciocínio' : 'Resultado',
            tool.output.isEmpty
                ? activity['complete'] == true
                      ? 'Sem saída'
                      : 'Aguardando resultado…'
                : tool.output,
          ),
          if (tool.family == ToolFamily.search &&
              tool.result['results'] is List)
            for (final raw in tool.result['results'] as List)
              if (object(raw)['url'] is String &&
                  [
                    'http',
                    'https',
                  ].contains(Uri.tryParse(object(raw)['url'])?.scheme) &&
                  Uri.tryParse(object(raw)['url'])?.userInfo == '')
                ListTile(
                  title: Text(
                    '${object(raw)['title'] ?? object(raw)['url']}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => launchUrl(
                    Uri.parse(object(raw)['url']),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
          if (tool.exitCode != null)
            Text(
              'Código de saída: ${tool.exitCode}',
              style: TextStyle(
                color: tool.failed ? colors.error : colors.onSurfaceVariant,
              ),
            ),
          if (tool.failed)
            const Text(
              'A ferramenta reportou uma falha. Consulte os detalhes recebidos.',
            ),
          if (!reasoning)
            ExpansionTile(
              title: const Text('Dados originais'),
              children: [
                if (tool.rawArgs != null)
                  _block(context, 'Argumentos', toolText(tool.rawArgs)),
                _block(context, 'Saída original', toolText(tool.rawResult)),
                _block(
                  context,
                  'Metadados',
                  toolText({
                    for (final entry in activity.entries)
                      if (![
                        'args',
                        'arguments',
                        'input',
                        'args_text',
                        'output',
                        'result',
                        'result_text',
                      ].contains(entry.key))
                        entry.key: entry.value,
                  }),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class SafeMarkdown extends StatelessWidget {
  final String data;
  const SafeMarkdown({super.key, required this.data});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MarkdownBody(
      data: data,
      selectable: true,
      builders: {'pre': _CodeBuilder()},
      sizedImageBuilder: (config) =>
          _RemoteImage(uri: config.uri, alt: config.alt),
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: TextStyle(fontSize: 16, height: 1.55, color: colors.onSurface),
        blockSpacing: 8,
        blockquotePadding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
        blockquoteDecoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          border: Border(left: BorderSide(color: colors.outline, width: 3)),
        ),
        listIndent: MediaQuery.textScalerOf(context).scale(24),
        listBullet: TextStyle(
          fontSize: 16,
          height: 1.55,
          color: colors.onSurface,
        ),
        code: TextStyle(
          fontSize: 13,
          fontFamily: 'monospace',
          backgroundColor: colors.surfaceContainerHighest,
        ),
      ),
      onTapLink: (_, href, _) async {
        final uri = Uri.tryParse(href ?? '');
        if (uri == null ||
            !['https', 'http'].contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          return;
        }
        final open = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Abrir ${uri.host}?'),
            content: SelectableText(uri.toString()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Abrir no navegador'),
              ),
            ],
          ),
        );
        if (open == true) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      },
    );
  }
}

class _CodeBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitText(md.Text text, TextStyle? preferredStyle) =>
      const SizedBox.shrink();
  @override
  bool isBlockElement() => true;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent.replaceFirst(RegExp(r'\n$'), '');
    final child = element.children?.firstOrNull;
    final language = child is md.Element
        ? (child.attributes['class'] ?? '').replaceFirst('language-', '')
        : '';
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .5)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: colors.surfaceContainerHighest.withValues(alpha: .6),
            padding: const EdgeInsets.only(left: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language.isEmpty ? 'Código' : language,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                IconButton(
                  tooltip: 'Copiar código',
                  icon: const Icon(Icons.copy_outlined, size: 16),
                  onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.55,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteImage extends StatefulWidget {
  final Uri uri;
  final String? alt;
  const _RemoteImage({required this.uri, this.alt});
  @override
  State<_RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<_RemoteImage> {
  bool allowed = false;
  @override
  Widget build(BuildContext context) {
    final uri = widget.uri;
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return const Text('Imagem indisponível');
    }
    if (!allowed) {
      return OutlinedButton.icon(
        onPressed: () => setState(() => allowed = true),
        icon: const Icon(Icons.image_outlined),
        label: Text('Carregar imagem de ${uri.host}'),
      );
    }
    return Image.network(
      uri.toString(),
      semanticLabel: widget.alt,
      errorBuilder: (_, _, _) =>
          const Text('Não foi possível carregar a imagem.'),
    );
  }
}
