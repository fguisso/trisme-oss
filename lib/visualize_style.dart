import 'package:flutter/material.dart';

String _cssColor(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

String visualizationStyles(ThemeData theme, TextScaler scaler) {
  final colors = theme.colorScheme;
  final body = theme.textTheme.bodyMedium;
  final button = theme.filledButtonTheme.style;
  final size = scaler.scale(body?.fontSize ?? 14);
  final title = scaler.scale(theme.textTheme.titleLarge?.fontSize ?? 22);
  final subtitle = scaler.scale(theme.textTheme.titleMedium?.fontSize ?? 16);
  final label = scaler.scale(theme.textTheme.labelMedium?.fontSize ?? 12);
  final buttonSize = scaler.scale(theme.textTheme.labelLarge?.fontSize ?? 14);
  // Secondary labels also sit on raised metrics, whose contrast is lower.
  final muted = colors.brightness == Brightness.light
      ? Color.lerp(colors.onSurfaceVariant, colors.onSurface, .12)!
      : colors.onSurfaceVariant;
  final tokens = <String, Color>{
    'card': colors.surface,
    'foreground': colors.onSurface,
    'muted-foreground': muted,
    'accent': colors.primary,
    'border': colors.outlineVariant,
    'surface-muted': colors.surfaceContainerLow,
    'surface-raised': colors.surfaceContainerHighest,
    'button': button?.backgroundColor?.resolve({}) ?? colors.onSurface,
    'button-label': button?.foregroundColor?.resolve({}) ?? colors.surface,
    'chart-1': colors.primary,
    'chart-2': colors.tertiary,
    'chart-3': colors.error,
    'chart-4': colors.onSurfaceVariant,
  };
  final tokenCss = tokens.entries
      .map((entry) => '--${entry.key}:${_cssColor(entry.value)} !important;')
      .join();
  final scheme = colors.brightness == Brightness.dark ? 'dark' : 'light';

  // Keep the app's surfaces and controls consistent even if the document
  // supplies a standalone stylesheet. Layout and illustration stay authorable.
  return '''
:root {
  color-scheme: $scheme !important;
  $tokenCss
  --chart-grid: var(--border) !important;
  --control-height: ${button?.minimumSize?.resolve({})?.height ?? 48}px;
  --body-size: ${size}px;
  --title-size: ${title}px;
  --subtitle-size: ${subtitle}px;
  --label-size: ${label}px;
  --button-size: ${buttonSize}px;
}
:where(*, *::before, *::after) { box-sizing: border-box; }
:where(html, body) {
  background: var(--card) !important;
  color: var(--foreground) !important;
}
:where(body) {
  margin: 0;
  padding: 16px;
  font-family: Roboto, system-ui, sans-serif !important;
  font-size: var(--body-size) !important;
  line-height: ${body?.height ?? 1.45} !important;
  overflow-wrap: anywhere;
}
:where(h1, h2, h3, p, figure, dl, dd) { margin: 0; }
:where(h1, h2) {
  font-weight: 600 !important;
  line-height: 1.2 !important;
}
:where(h1) { font-size: var(--title-size) !important; }
:where(h2) { font-size: var(--subtitle-size) !important; }
:where(h3) { font-size: var(--body-size); font-weight: 600; }
:where(h1, h2, h3, p, figure, table, details, dl) + :where(h1, h2, h3, p, figure, table, details, dl) {
  margin-block-start: 12px;
}
:where(caption, figcaption, .trisme-muted) { color: var(--muted-foreground); }
:where(figcaption, .trisme-muted) {
  font-size: var(--label-size);
}
:where(figcaption) { margin-block-start: 8px; }
:where(img, svg, canvas) { max-inline-size: 100%; block-size: auto; }
:where(svg:not([aria-hidden="true"])) { font-family: inherit; }
:where(svg text:not([fill])) { fill: currentColor; }
:where(svg[data-trisme-transparent] text:not([fill])) { fill: var(--foreground) !important; }
:where(button, select, input) {
  font: inherit !important;
  font-size: var(--button-size) !important;
}
:where(button, select, input:not([type="checkbox"], [type="radio"], [type="range"], [type="color"])) {
  min-block-size: var(--control-height) !important;
  max-inline-size: 100%;
  padding: 8px 16px !important;
  border: 1px solid transparent !important;
  border-radius: 28px !important;
}
:where(button) {
  background: var(--button) !important;
  color: var(--button-label) !important;
  font-weight: 600 !important;
  cursor: pointer;
}
:where(button.trisme-secondary, button[aria-pressed="false"], button[aria-pressed="true"]) {
  background: var(--surface-raised) !important;
  color: var(--foreground) !important;
  border-color: var(--border) !important;
}
:where(button[aria-pressed="true"]) { border-color: var(--accent) !important; }
:where([role="tablist"]) { display: flex; flex-wrap: wrap; gap: 8px; }
:where(button[role="tab"]) {
  background: transparent !important;
  color: var(--muted-foreground) !important;
  border-color: transparent !important;
}
:where(button[role="tab"][aria-selected="true"]) {
  background: var(--surface-raised) !important;
  color: var(--foreground) !important;
}
:where(button:disabled) { opacity: .5; cursor: default; }
:where(select, input:not([type="checkbox"], [type="radio"], [type="range"], [type="color"])) {
  color: var(--foreground) !important;
  background: var(--surface-raised) !important;
}
:where(input, progress) { accent-color: var(--accent); }
:where(input[type="range"][data-trisme-field]) {
  inline-size: 100%;
  min-block-size: var(--control-height);
  margin: 0;
}
:where(:focus-visible) { outline: 2px solid var(--accent); outline-offset: 2px; }
:where(details) { border-block: 1px solid var(--border); }
:where(summary) { padding-block: 12px; cursor: pointer; font-weight: 600; }
:where(details > :last-child:not(summary)) { margin-block-end: 12px; }
:where(table) {
  inline-size: 100%;
  border-collapse: collapse;
  font-variant-numeric: tabular-nums;
}
:where(th, td) {
  border-block-end: 1px solid var(--border) !important;
  padding: 8px 6px;
  text-align: start;
  vertical-align: top;
}
:where(th) { background: var(--surface-muted) !important; font-weight: 600; }
:where(th[data-number], td[data-number]) { text-align: end; }
:where(.trisme-stack) { display: grid; gap: 12px; }
:where(.trisme-row) { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
:where(.trisme-grid) {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 130px), 1fr));
  gap: 8px;
}
@media (max-width: 480px) {
  :where(.trisme-grid:has(> .trisme-panel)) {
    grid-template-columns: minmax(0, 1fr) !important;
  }
  :where(.trisme-grid:has(> .trisme-stat)) {
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 116px), 1fr)) !important;
  }
}
:where(.trisme-panel) {
  padding: 12px !important;
  border: 1px solid var(--border) !important;
  border-radius: 16px !important;
  background: var(--surface-muted) !important;
  color: var(--foreground) !important;
}
:where(body > main > .trisme-panel:only-child) {
  padding: 0 !important;
  border: 0 !important;
  background: transparent !important;
}
:where(.trisme-stat) {
  font-size: var(--title-size) !important;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  background: transparent !important;
}
:where(.trisme-grid > .trisme-stat) {
  display: grid;
  align-content: start;
  gap: 4px;
  padding: 12px;
  border-radius: 12px;
  background: var(--surface-raised) !important;
}
:where(.trisme-grid > .trisme-stat strong) { font-size: var(--subtitle-size) !important; }
:where(.trisme-scroll) { overflow-x: auto; }
''';
}
