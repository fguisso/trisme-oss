import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Isolates animation from the list and stops on lifecycle, reduced motion,
/// route TickerMode and scroll viewport changes.
class StatusMotion extends StatefulWidget {
  final Widget Function(BuildContext, double) builder;
  const StatusMotion({super.key, required this.builder});
  @override
  State<StatusMotion> createState() => _StatusMotionState();
}

class _StatusMotionState extends State<StatusMotion>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  ScrollPosition? position;
  bool foreground = true;
  @override
  void initState() {
    super.initState();
    foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    position?.removeListener(_sync);
    position = Scrollable.maybeOf(context)?.position;
    position?.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    var visible = true;
    final render = context.findRenderObject();
    if (position != null &&
        render != null &&
        render.attached &&
        render is RenderBox &&
        render.hasSize) {
      final viewport = RenderAbstractViewport.maybeOf(render);
      if (viewport != null) {
        final top = viewport.getOffsetToReveal(render, 0).offset;
        visible =
            top + render.size.height > position!.pixels &&
            top < position!.pixels + position!.viewportDimension;
      }
    }
    final enabled =
        foreground &&
        visible &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.accessibleNavigationOf(context);
    if (enabled && !controller.isAnimating) {
      controller.repeat();
    }
    if (!enabled) {
      controller.stop();
      controller.value = .5;
    }
  }

  @override
  void dispose() {
    position?.removeListener(_sync);
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: controller,
      builder: (context, _) => widget.builder(context, controller.value),
    ),
  );
}

class ThinkingText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  const ThinkingText({super.key, this.text = 'Pensando', this.style});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return StatusMotion(
      builder: (context, phase) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment(-3 + phase * 6, 0),
          end: Alignment(-1 + phase * 6, 0),
          colors: [
            colors.onSurfaceVariant,
            colors.onSurface,
            colors.onSurfaceVariant,
          ],
        ).createShader(rect),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style ?? const TextStyle(fontSize: 14),
        ),
      ),
    );
  }
}

class ConnectedIndicator extends StatelessWidget {
  const ConnectedIndicator({super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Conectado no último estado consultado',
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusMotion(
            builder: (context, phase) => Opacity(
              opacity: .7 + .3 * (1 - (phase * 2 - 1).abs()),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF78D99C)
                      : const Color(0xFF16783D),
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
          const Flexible(child: Text('Conectado')),
        ],
      ),
    ),
  );
}
