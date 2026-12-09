import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:re_editor/re_editor.dart';

import '../../lsp/lsp_client.dart';
import '../../plugins/plugin.dart';
import '../../workspace/editorconfig.dart';
import '../lsp_widgets.dart';
import 'diagnostic_spans.dart';

/// Indentation found in a file: tabs, or N spaces (null = no evidence).
({bool tabs, int? size}) detectIndent(String text) {
  var tabs = 0, spaces = 0;
  final widths = <int, int>{};
  var prev = 0;
  var lines = 0;
  for (final line in text.split('\n')) {
    if (++lines > 2000) break;
    if (line.trim().isEmpty) continue;
    if (line.startsWith('\t')) {
      tabs++;
      continue;
    }
    var n = 0;
    while (n < line.length && line.codeUnitAt(n) == 32) {
      n++;
    }
    if (n > 0) spaces++;
    final delta = (n - prev).abs();
    if (delta >= 2 && delta <= 8) widths[delta] = (widths[delta] ?? 0) + 1;
    prev = n;
  }
  if (tabs > spaces) return (tabs: true, size: null);
  if (widths.isEmpty) return (tabs: false, size: null);
  final best = widths.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  return (tabs: false, size: best);
}

TextLineBreak detectLineBreak(String text) {
  final i = text.indexOf('\n');
  if (i > 0 && text.codeUnitAt(i - 1) == 13) return TextLineBreak.crlf;
  return TextLineBreak.lf;
}

/// An open editor tab: text controller, language, save state and its
/// language-server session.
class OpenDoc {
  final String path;
  final String uri;
  final String name;
  final CodeLineEditingController controller;
  final CodeFindController find;
  final PluginManifest? language;
  final int indentSize;
  final TextLineBreak lineBreak;

  /// `.editorconfig` rules for this file (applied on save).
  EditorConfig editorConfig = EditorConfig.none;
  CodeLines saved;

  LspClient? lsp;
  final diagnostics = ValueNotifier<List<Diagnostic>>(const []);
  late final prompts = LspPromptsBuilder(
    client: () => lsp,
    uri: () => uri,
    languageId: () => language?.id,
    highlightId: () => language?.highlight,
    texts: () => [controller.text],
  );
  VoidCallback? _diagListener;
  Timer? _changeTimer;
  CodeLines? _sentLines;

  /// Breakpoints (0-based lines) and the line where the debugger stopped.
  final breakpoints = ValueNotifier<Set<int>>(const {});
  final execLine = ValueNotifier<int?>(null);

  /// Parameter hints of the call being typed (null: none).
  final signature = ValueNotifier<SignatureHelp?>(null);
  CodeLines? _sigLines;
  int _sigLine = -1, _sigGen = 0;
  Timer? _sigTimer;

  OpenDoc._(this.path, this.uri, this.name, this.controller, this.language, this.indentSize, this.lineBreak)
    : find = CodeFindController(controller),
      saved = controller.codeLines {
    _sentLines = controller.codeLines;
    _sigLines = controller.codeLines;
    controller.addListener(_maybeSync);
    controller.addListener(_maybeSignature);
  }

  /// Typing `(` or `,` asks the server for parameter hints; typing inside the
  /// call refreshes them; `)`, leaving the line or a selection hides them.
  void _maybeSignature() {
    final c = lsp;
    final sel = controller.selection;
    final typed = !identical(controller.codeLines, _sigLines);
    _sigLines = controller.codeLines;
    if (c == null || c.signatureTriggers.isEmpty || !sel.isCollapsed || (sel.extentIndex != _sigLine && !typed)) {
      if (signature.value != null && (sel.extentIndex != _sigLine || !sel.isCollapsed)) signature.value = null;
      return;
    }
    if (!typed) return;
    final line = controller.codeLines[sel.extentIndex].text;
    final col = sel.extentOffset.clamp(0, line.length);
    final ch = col > 0 ? line[col - 1] : '';
    if (ch == ')' || ch == ';') {
      signature.value = null;
      return;
    }
    if (!c.signatureTriggers.contains(ch) && signature.value == null) return;
    _sigLine = sel.extentIndex;
    _sigTimer?.cancel();
    final gen = ++_sigGen;
    _sigTimer = Timer(const Duration(milliseconds: 180), () async {
      flushLsp();
      try {
        final h = await c.signatureHelp(uri, LspPosition(sel.extentIndex, col));
        if (gen == _sigGen) signature.value = h;
      } catch (_) {
        if (gen == _sigGen) signature.value = null;
      }
    });
  }

  factory OpenDoc.open({
    required String path,
    required String uri,
    required String name,
    required String text,
    required PluginManifest? language,
    required int defaultIndent,
    EditorConfig editorConfig = EditorConfig.none,
  }) {
    final indent = detectIndent(text);
    final size = editorConfig.indentSize ?? indent.size ?? defaultIndent;
    final lb = detectLineBreak(text);
    // Diagnostics are drawn as wavy underlines by the span builder; it reads
    // the doc's current list (assigned once the doc exists).
    late final OpenDoc doc;
    final lower = path.toLowerCase();
    final showColors = const {'css', 'scss', 'sass', 'less', 'styl', 'html', 'htm', 'vue', 'svelte', 'astro'}
        .contains(lower.contains('.') ? lower.substring(lower.lastIndexOf('.') + 1) : '');
    final controller = CodeLineEditingController(
      codeLines: text.codeLines,
      options: CodeLineOptions(indentSize: size, lineBreak: lb),
      spanBuilder: ({required context, required index, required codeLine, required textSpan, required style}) {
        final under = underlineRanges(textSpan, diagnosticRangesOnLine(doc.diagnostics.value, index, codeLine.text.length));
        return showColors ? restyleRanges(under, colorSwatchRanges(codeLine.text)) : under;
      },
    );
    doc = OpenDoc._(path, uri, name, controller, language, size, lb)..editorConfig = editorConfig;
    doc.diagnostics.addListener(controller.forceRepaint);
    return doc;
  }

  /// Undo back to the saved state restores the same CodeLines instance, so
  /// identity is both cheap (no full-text compare on big files) and exact.
  bool get dirty => !identical(controller.codeLines, saved);

  String get lineBreakLabel => lineBreak == TextLineBreak.crlf ? 'CRLF' : 'LF';

  void attachLsp(LspClient client) {
    lsp = client;
    client.didOpen(uri, controller.text);
    _sentLines = controller.codeLines;
    void listener() => diagnostics.value = client.diagnostics.value[uri] ?? const [];
    _diagListener = listener;
    client.diagnostics.addListener(listener);
    listener();
  }

  void detachLsp() {
    final l = _diagListener;
    if (l != null) lsp?.diagnostics.removeListener(l);
    _diagListener = null;
    lsp = null;
    diagnostics.value = const [];
  }

  /// Debounced full-text sync: one didChange per typing pause, not per key.
  void _maybeSync() {
    if (lsp == null || identical(controller.codeLines, _sentLines)) return;
    _changeTimer?.cancel();
    _changeTimer = Timer(const Duration(milliseconds: 350), flushLsp);
  }

  void flushLsp() {
    _changeTimer?.cancel();
    final c = lsp;
    if (c == null || identical(controller.codeLines, _sentLines)) return;
    _sentLines = controller.codeLines;
    c.didChange(uri, controller.text);
  }

  LspPosition get cursor => LspPosition(controller.selection.extentIndex, controller.selection.extentOffset);

  void dispose() {
    _changeTimer?.cancel();
    final l = _diagListener;
    if (l != null) lsp?.diagnostics.removeListener(l);
    lsp?.didClose(uri);
    controller.removeListener(_maybeSync);
    controller.removeListener(_maybeSignature);
    _sigTimer?.cancel();
    signature.dispose();
    breakpoints.dispose();
    execLine.dispose();
    diagnostics.dispose();
    find.dispose();
    controller.dispose();
  }
}
