import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'gateway.dart';
import 'visualize_form.dart';
import 'visualize_style.dart';

class VisualizeArtifact {
  final String? file;
  final String? html;
  const VisualizeArtifact.file(String this.file) : html = null;
  const VisualizeArtifact.inline(String this.html) : file = null;

  String get label => file?.split(RegExp(r'[/\\]')).last ?? 'Visualize';
}

typedef VisualizePart = ({String markdown, VisualizeArtifact? artifact});

final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})([^\r\n]*)$');
final _preview = RegExp(r'^ {0,3}::preview\{([^\r\n]{1,1024})\}\s*$');
final _attribute = RegExp(
  r'''(?:^|\s)([a-z][a-z\d_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  caseSensitive: false,
);
final _previewName = RegExp(r'\.(?:html?|svg)$', caseSensitive: false);

List<VisualizePart> splitVisualizations(String text) {
  final parts = <VisualizePart>[];
  final lines = text.split('\n');
  var start = 0;
  int? opening;
  String? fence;
  var visualize = false;

  void emit(int end, VisualizeArtifact artifact) {
    if (end > start) {
      final markdown = lines.getRange(start, end).join('\n');
      if (markdown.trim().isNotEmpty) {
        parts.add((markdown: markdown, artifact: null));
      }
    }
    parts.add((markdown: '', artifact: artifact));
  }

  for (final (i, raw) in lines.indexed) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    final mark = _fence.firstMatch(line);
    if (fence != null) {
      if (mark != null &&
          mark[1]!.startsWith(fence) &&
          mark[2]!.trim().isEmpty) {
        if (visualize && i > opening! + 1) {
          final html = lines.getRange(opening + 1, i).join('\n');
          if (html.trim().isNotEmpty) {
            emit(opening, VisualizeArtifact.inline(html));
            start = i + 1;
          }
        }
        fence = null;
      }
      continue;
    }
    if (mark != null) {
      fence = mark[1]!;
      opening = i;
      visualize = mark[2]!.trim().toLowerCase() == 'visualize';
      continue;
    }
    final attributes = _preview.firstMatch(line)?[1];
    if (attributes == null) continue;
    final fileAttribute = _attribute
        .allMatches(attributes)
        .where((attribute) => attribute[1]!.toLowerCase() == 'file')
        .firstOrNull;
    final file = (fileAttribute?[2] ?? fileAttribute?[3])?.trim();
    if (file == null || !_validPreviewPath(file)) continue;
    emit(i, VisualizeArtifact.file(file));
    start = i + 1;
  }
  if (parts.isEmpty) return [(markdown: text, artifact: null)];
  final tail = lines.skip(start).join('\n');
  if (tail.trim().isNotEmpty) parts.add((markdown: tail, artifact: null));
  return parts;
}

bool _validPreviewPath(String path) =>
    _previewName.hasMatch(path) &&
    !path.contains(RegExp(r'[\x00-\x1f?#]')) &&
    !path.startsWith('//') &&
    !path.startsWith('\\') &&
    !RegExp(r'^[a-z][a-z\d+.-]*:', caseSensitive: false).hasMatch(
      path.replaceFirst(RegExp(r'^[a-z]:[/\\]', caseSensitive: false), ''),
    ) &&
    !path.split(RegExp(r'[/\\]')).contains('..');

const _maxHtmlBytes = 512 * 1024;

Future<String> loadVisualization(
  VisualizeArtifact artifact, {
  required HermesGateway? gateway,
  required String? directory,
  String? sessionId,
}) async {
  final String html;
  if (artifact.html case final inline?) {
    html = inline;
  } else {
    final file = artifact.file!;
    if (!_validPreviewPath(file)) {
      throw GatewayFailure('O caminho do arquivo da visualização é inválido.');
    }
    if (gateway == null || gateway.closed) {
      throw GatewayFailure('Reconecte ao Hermes para abrir o arquivo.');
    }
    final absolute =
        file.startsWith('/') ||
        file.startsWith('~/') ||
        RegExp(r'^[a-z]:[/\\]', caseSensitive: false).hasMatch(file);
    var path = file;
    if (!absolute) {
      var cwd = directory;
      if ((cwd == null || cwd.isEmpty) && sessionId != null) {
        final session = await gateway.request(
          'GET',
          '/api/sessions/${Uri.encodeComponent(sessionId)}',
        );
        if (session['cwd'] case final String reported) cwd = reported;
      }
      if (cwd == null || cwd.isEmpty) {
        throw GatewayFailure(
          'O Hermes precisa informar o diretório desta conversa para abrir o arquivo.',
        );
      }
      final separator = cwd.contains('\\') ? '\\' : '/';
      path = cwd.endsWith(separator) ? '$cwd$file' : '$cwd$separator$file';
    }
    final result = await gateway.request(
      'GET',
      '/api/fs/read-text',
      query: {'path': path},
    );
    if (result['truncated'] == true ||
        result['binary'] == true ||
        result['text'] is! String) {
      throw GatewayFailure('O Hermes não retornou o arquivo completo.');
    }
    html = result['text'] as String;
  }
  if (html.length > _maxHtmlBytes || utf8.encode(html).length > _maxHtmlBytes) {
    throw GatewayFailure('A visualização excede 512 KB.');
  }
  return html;
}

const _contentPolicy =
    "default-src 'none'; script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; img-src data: blob:; font-src data:; "
    "media-src data: blob:; base-uri 'none'; form-action 'none'; connect-src 'none'";

const _androidRestrictions = MethodChannel('dev.guisso.hermes/visualize');
const _receiveFrameTheme = '''
<script>
(() => {
  const styles = document.getElementById('trisme-preview-theme');
  window.addEventListener('message', ({source, data}) => {
    if (source !== parent || data?.type !== 'visualize-theme' ||
        typeof data.css !== 'string' || styles.textContent === data.css) return;
    styles.textContent = data.css;
    window.dispatchEvent(new Event('trisme-theme-change'));
  });
})();
</script>
''';
const _measureFrame = '''
<script>
document.addEventListener('DOMContentLoaded', () => {
  const body = document.body;
  for (const svg of body.querySelectorAll('svg')) {
    const style = getComputedStyle(svg);
    if (style.backgroundImage === 'none' && style.backgroundColor === 'rgba(0, 0, 0, 0)') {
      svg.setAttribute('data-trisme-transparent', '');
    }
  }
  const report = () => parent.postMessage({
    type: 'visualize-height',
    height: Math.ceil(Math.max(body.getBoundingClientRect().height, body.scrollHeight))
  }, '*');
  new ResizeObserver(report).observe(body);
  window.addEventListener('load', report);
  report();
});
</script>
''';
String _collectFrameValues(String fields) =>
    '''
<script>
document.addEventListener('DOMContentLoaded', () => {
  const fields = $fields;
  const report = () => {
    const values = Object.create(null);
    for (const field of fields) {
      const matches = document.querySelectorAll('[data-trisme-field="' + field + '"]');
      if (matches.length === 1 && typeof matches[0].value === 'string') {
        const value = matches[0].value;
        if (value.length <= 256) values[field] = value;
      }
    }
    parent.postMessage({type: 'visualize-values', values}, '*');
  };
  document.addEventListener('input', report, true);
  document.addEventListener('change', report, true);
  window.addEventListener('load', report);
  report();
});
</script>
''';

String _receiveFrameData(String fields) =>
    '''
<script>
(() => {
  let theme;
  const publish = () => {
    if (theme) document.querySelector('iframe')?.contentWindow?.postMessage(theme, '*');
  };
  document.addEventListener('load', event => {
    if (event.target?.tagName === 'IFRAME') publish();
  }, true);
  window.trismeApplyPreviewTheme = ({scheme, background, css}) => {
    document.documentElement.style.colorScheme = scheme;
    if (document.body) document.body.style.backgroundColor = background;
    theme = {type: 'visualize-theme', css};
    publish();
  };
})();
window.addEventListener('message', (event) => {
  const frame = document.querySelector('iframe');
  if (event.source !== frame?.contentWindow || event.origin !== 'null') return;
  const data = event.data;
  if (data?.type === 'visualize-height' && Number.isFinite(data.height)) {
    window.trismePreviewHeight = Math.min(10000, Math.max(0, data.height));
  }
  if (data?.type === 'visualize-values') {
    const fields = $fields;
    const values = data.values;
    window.trismePreviewValues = false;
    if (fields.length && values && typeof values === 'object' &&
        fields.every(field => Object.prototype.hasOwnProperty.call(values, field) &&
          typeof values[field] === 'string' && values[field].length <= 256)) {
      window.trismePreviewValues = Object.fromEntries(fields.map(field => [field, values[field]]));
    }
  }
});
</script>
''';

String _previewScheme(ThemeData theme) =>
    theme.brightness == Brightness.dark ? 'dark' : 'light';

String _previewBackground(ThemeData theme) =>
    '#${theme.colorScheme.surface.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

String buildVisualizationDocument(
  String html,
  ThemeData theme, {
  TextScaler textScaler = TextScaler.noScaling,
  VisualizeFormSpec? form,
}) {
  final fields = form?.readsHtml == true
      ? form!.fields.map((field) => field.id).toList()
      : const <String>[];
  final encodedFields = jsonEncode(fields);
  String prelude(String frames) =>
      '<meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta http-equiv="Content-Security-Policy" content="$_contentPolicy; frame-src $frames">'
      '<meta name="referrer" content="no-referrer">';
  final child =
      '<!doctype html><html lang="pt-BR" data-trisme-visualize>'
      '<head>${prelude("'none'")}<style id="trisme-preview-theme">'
      '${visualizationStyles(theme, textScaler)}'
      '</style>$_receiveFrameTheme$_measureFrame'
      '${fields.isEmpty ? '' : _collectFrameValues(encodedFields)}</head>$html</html>';
  final srcdoc = const HtmlEscape(HtmlEscapeMode.attribute).convert(child);
  // The generated document runs in an opaque origin, with no same-origin
  // access, popups, top navigation, forms, or an injected native interface.
  return '<!doctype html><html lang="pt-BR"><head>${prelude('about:')}'
      '<style>html{color-scheme:${_previewScheme(theme)}}'
      'html,body,iframe{margin:0;width:100%;height:100%;border:0;display:block}'
      'body{background:${_previewBackground(theme)}}</style>'
      '${_receiveFrameData(encodedFields)}</head><body>'
      '<iframe title="Visualize" sandbox="allow-scripts" referrerpolicy="no-referrer"'
      ' srcdoc="$srcdoc"></iframe></body></html>';
}

class VisualizeInline extends StatefulWidget {
  final VisualizeArtifact artifact;
  final Future<String> Function() load;
  final Future<void> Function(String)? onSend;
  const VisualizeInline({
    super.key,
    required this.artifact,
    required this.load,
    this.onSend,
  });

  @override
  State<VisualizeInline> createState() => _VisualizeInlineState();
}

class _VisualizeInlineState extends State<VisualizeInline> {
  static const _minHeight = 96.0;
  static const _initialHeight = 240.0;
  static const _expandedLimit = 1200.0;
  WebViewController? _controller;
  String? _error;
  var _request = 0;
  var _height = _initialHeight;
  var _heightSample = 0;
  Timer? _heightTimer;
  var _expanded = false;
  var _collapsed = false;
  late bool _requested;
  ThemeData? _theme;
  TextScaler _textScaler = TextScaler.noScaling;
  String? _loadedHtml;
  VisualizeFormSpec? _form;
  bool _invalidForm = false;
  bool _reviewing = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant VisualizeInline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artifact.file != widget.artifact.file ||
        oldWidget.artifact.html != widget.artifact.html) {
      _prepare();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final changed = _theme != theme || _textScaler != scaler;
    _theme = theme;
    _textScaler = scaler;
    if (_controller case final controller? when changed) {
      unawaited(_syncTheme(controller, _request));
    }
  }

  void _prepare() {
    _request++;
    _heightTimer?.cancel();
    _requested = widget.artifact.html != null;
    _controller = null;
    _error = null;
    _loadedHtml = null;
    _form = null;
    _invalidForm = false;
    _expanded = false;
    _collapsed = false;
    _height = _initialHeight;
    if (_requested) _scheduleOpen();
  }

  void _scheduleOpen() {
    final request = _request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && request == _request) _open();
    });
  }

  @override
  void dispose() {
    _heightTimer?.cancel();
    super.dispose();
  }

  Future<void> _syncTheme(WebViewController controller, int request) async {
    final theme = _theme!;
    final scaler = _textScaler;
    bool current() =>
        mounted &&
        request == _request &&
        theme == _theme &&
        scaler == _textScaler;
    if (!current()) return;
    try {
      await controller.setBackgroundColor(theme.colorScheme.surface);
      if (!current()) return;
      final data = jsonEncode({
        'scheme': _previewScheme(theme),
        'background': _previewBackground(theme),
        'css': visualizationStyles(theme, scaler),
      });
      await controller.runJavaScript(
        'window.trismeApplyPreviewTheme?.($data);',
      );
    } on PlatformException {
      // Page completion resyncs a preview that was still loading.
    }
    if (current()) _sampleHeight(controller, request);
  }

  void _sampleHeight(WebViewController controller, int request) {
    if (!mounted || request != _request) return;
    final sample = ++_heightSample;
    _heightTimer?.cancel();
    bool current() => mounted && request == _request && sample == _heightSample;

    Future<void> measure(int remaining) async {
      if (!current()) return;
      try {
        final value = await controller.runJavaScriptReturningResult(
          'window.trismePreviewHeight || 0',
        );
        if (!current()) return;
        final size = value is num
            ? value.toDouble()
            : double.tryParse('$value');
        if (size != null && size.isFinite && size > 0) {
          final height = size.clamp(_minHeight, 10000.0);
          if ((height - _height).abs() >= 2) setState(() => _height = height);
        }
      } on PlatformException {
        // A reloading or destroyed surface can keep the last measured height.
      }
      if (current() && remaining > 0) {
        _heightTimer = Timer(const Duration(milliseconds: 270), () {
          unawaited(measure(remaining - 1));
        });
      }
    }

    unawaited(measure(4));
  }

  Future<void> _reviewHtmlValues(
    WebViewController controller,
    VisualizeFormSpec form,
  ) async {
    if (_reviewing || widget.onSend == null) return;
    final request = _request;
    bool current() => mounted && request == _request;
    setState(() => _reviewing = true);
    try {
      final Map<String, Object> values;
      try {
        final snapshot = await controller.runJavaScriptReturningResult(
          'window.trismePreviewValues || false',
        );
        values = form.readHtmlValues(snapshot);
      } on FormatException {
        if (current()) _showUnavailableValues();
        return;
      } on PlatformException {
        if (current()) _showUnavailableValues();
        return;
      }
      if (!mounted || request != _request || widget.onSend == null) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Conferir dados do Visualize'),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in form.fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('${field.label}: ${values[field.id]}'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enviar ao Hermes'),
            ),
          ],
        ),
      );
      if (confirmed == true && current()) {
        await widget.onSend?.call(form.encodeMessage(values));
      }
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  void _showUnavailableValues() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Confira os campos da visualização antes de enviar.'),
      ),
    );
  }

  Future<void> _open() async {
    final request = ++_request;
    bool current() => mounted && request == _request;
    setState(() {
      _requested = true;
      _error = null;
      _controller = null;
    });
    try {
      final html = _loadedHtml ?? await widget.load();
      if (!current()) return;
      if (_loadedHtml == null) {
        try {
          _form = VisualizeFormSpec.parse(html);
        } on FormatException {
          _invalidForm = true;
        }
      }
      _loadedHtml = html;
      final controller = WebViewController();
      await controller.setBackgroundColor(_theme!.colorScheme.surface);
      if (controller.platform case final AndroidWebViewController android) {
        await _androidRestrictions.invokeMethod<void>(
          'restrict',
          android.webViewIdentifier,
        );
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) => unawaited(_syncTheme(controller, request)),
          onNavigationRequest: (request) =>
              request.url == 'about:blank' || request.url == 'about:srcdoc'
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (error) {
            if (current() && error.isForMainFrame == true) {
              setState(
                () => _error = 'Não foi possível renderizar esta visualização.',
              );
            }
          },
        ),
      );
      if (!current()) return;
      await controller.loadHtmlString(
        buildVisualizationDocument(
          html,
          _theme!,
          textScaler: _textScaler,
          form: _form,
        ),
      );
      if (current()) {
        setState(() => _controller = controller);
        _sampleHeight(controller, request);
      }
    } catch (e) {
      if (!current()) return;
      setState(
        () => _error = e is GatewayFailure && e.code == null
            ? e.message
            : 'Não foi possível abrir esta visualização.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final collapsedLimit = (MediaQuery.sizeOf(context).height * .65).clamp(
      200.0,
      560.0,
    );
    final limit = _expanded ? _expandedLimit : collapsedLimit;
    final controller = _controller;
    return Card.outlined(
      margin: const EdgeInsets.symmetric(vertical: 8),
      clipBehavior: Clip.antiAlias,
      child: switch ((_requested, _error, controller)) {
        (false, _, _) => ListTile(
          leading: const Icon(Icons.insert_chart_outlined_rounded),
          title: Text(
            widget.artifact.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: const Text('Carregar visualização'),
          trailing: const Icon(Icons.download_rounded),
          onTap: _open,
        ),
        (_, final String error, _) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(error),
              TextButton(
                onPressed: _open,
                child: const Text('Tentar novamente'),
              ),
            ],
          ),
        ),
        (_, _, null) => const SizedBox(
          height: _minHeight,
          child: Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: 'Carregando visualização',
            ),
          ),
        ),
        (_, _, final WebViewController webView) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.artifact.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Semantics(
                    expanded: !_collapsed,
                    child: IconButton(
                      tooltip: _collapsed
                          ? 'Expandir visualização'
                          : 'Recolher visualização',
                      onPressed: () => setState(() => _collapsed = !_collapsed),
                      icon: Icon(
                        _collapsed
                            ? Icons.expand_more_rounded
                            : Icons.expand_less_rounded,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Visibility(
              visible: !_collapsed,
              // Keep the WebView and native fields mounted across toggles.
              maintainState: true,
              child: _previewBody(webView, limit, collapsedLimit),
            ),
          ],
        ),
      },
    );
  }

  Widget _previewBody(
    WebViewController webView,
    double limit,
    double collapsedLimit,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: _height.clamp(_minHeight, limit),
        child: Listener(
          onPointerUp: (_) => _sampleHeight(webView, _request),
          child: WebViewWidget(
            key: ObjectKey(webView),
            controller: webView,
            gestureRecognizers: _expanded && _height > limit
                ? {Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new)}
                : const {},
          ),
        ),
      ),
      if (_height > collapsedLimit)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() => _expanded = !_expanded),
            icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(
              _expanded
                  ? 'Reduzir altura da prévia'
                  : 'Mostrar visualização completa',
            ),
          ),
        ),
      if (_invalidForm)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('O Hermes enviou uma definição inválida para os campos.'),
        ),
      if (_form case final form?)
        if (form.readsHtml)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: FilledButton(
              onPressed: _reviewing || widget.onSend == null
                  ? null
                  : () => _reviewHtmlValues(webView, form),
              child: const Text('Revisar dados para enviar'),
            ),
          )
        else
          VisualizeForm(
            key: ObjectKey(form),
            spec: form,
            onSend: widget.onSend,
          ),
    ],
  );
}
