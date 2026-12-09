import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import '../lsp/local_completion.dart';
import '../lsp/lsp_client.dart';

bool _isWordChar(int c) =>
    (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c > 127;

/// Completion prompt backed by an LSP item.
class LspPrompt extends CodePrompt {
  final CompletionItem item;
  LspPrompt(this.item) : super(word: item.label);

  @override
  CodeAutocompleteResult get autocomplete {
    final (text, start, end) = item.expandSelection();
    return CodeAutocompleteResult(
      input: '',
      word: text,
      selection: TextSelection(baseOffset: start, extentOffset: end),
    );
  }

  @override
  bool match(String input) => matches(item, input);

  static bool matches(CompletionItem item, String input) {
    if (input.isEmpty) return true;
    final f = item.filterText.toLowerCase();
    final q = input.toLowerCase();
    if (f.startsWith(q)) return true;
    // Subsequence (camelCase-ish): "gEBI" matches getElementById.
    var i = 0;
    for (final c in f.split('')) {
      if (i < q.length && c == q[i]) i++;
    }
    return i == q.length;
  }
}

/// Completion for every language. Built-in items (grammar keywords, words
/// of the open files, snippets) are computed synchronously, so suggestions
/// appear even with no language server. When a server runs, re_editor asks
/// synchronously but LSP answers asynchronously: the cached server list for
/// the current word is served (filtered by what was typed since) and
/// refreshed in the background; fresh results update the open popup in place
/// through its notifier. A placeholder "loading" item is never shown, so
/// Enter is never swallowed.
class LspPromptsBuilder implements CodeAutocompletePromptsBuilder {
  LspClient? Function() client;
  final String Function() uri;

  /// Plugin id (snippets) and highlight grammar id (keywords).
  final String? Function() languageId;
  final String? Function() highlightId;

  /// Texts whose identifiers are offered (the open documents).
  Iterable<String> Function() texts;

  LspPromptsBuilder({
    required this.client,
    required this.uri,
    String? Function()? languageId,
    String? Function()? highlightId,
    Iterable<String> Function()? texts,
  }) : languageId = languageId ?? (() => null),
       highlightId = highlightId ?? (() => null),
       texts = texts ?? (() => const []);

  // Cache key: the document line and the column where the current word starts.
  int _line = -1, _wordStart = -1;
  String _uri = '';
  List<CompletionItem> _items = const [];
  int _gen = 0;

  // Document identifiers, recomputed at most every 1.5 s (big files).
  List<CompletionItem> _words = const [];
  DateTime _wordsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Set by the view builder while the popup is visible.
  ValueNotifier<CodeAutocompleteEditingValue>? visible;
  String _lastInput = '';

  List<CompletionItem> _local() {
    final now = DateTime.now();
    if (now.difference(_wordsAt) > const Duration(milliseconds: 1500)) {
      _words = documentWords(texts());
      _wordsAt = now;
    }
    return [...languageSnippets(languageId()), ...languageKeywords(languageId(), highlightId()), ..._words];
  }

  @override
  CodeAutocompleteEditingValue? build(BuildContext context, CodeLine codeLine, CodeLineSelection selection) {
    if (!selection.isCollapsed) return null;
    final c = client();
    final live = c != null && c.isReady;
    final text = codeLine.text;
    final col = selection.extentOffset.clamp(0, text.length);
    var start = col;
    while (start > 0 && _isWordChar(text.codeUnitAt(start - 1))) {
      start--;
    }
    final input = text.substring(start, col);
    final before = start > 0 ? text[start - 1] : '';
    final trigger = live && input.isEmpty && c.completionTriggers.contains(before) ? before : null;
    if (input.isEmpty && trigger == null) return null;
    // Digits are numbers, not identifiers.
    if (input.isNotEmpty && input.codeUnitAt(0) >= 48 && input.codeUnitAt(0) <= 57) return null;

    if (live) {
      final key = (selection.extentIndex, start, uri());
      if (key != (_line, _wordStart, _uri)) {
        _line = selection.extentIndex;
        _wordStart = start;
        _uri = uri();
        _items = const [];
        _fetch(c, LspPosition(selection.extentIndex, col), trigger);
      }
    } else {
      _items = const [];
      _line = -1;
    }
    _lastInput = input;
    final prompts = _filtered(input);
    return prompts.isEmpty ? null : CodeAutocompleteEditingValue(input: input, prompts: prompts, index: 0);
  }

  List<CodePrompt> _filtered(String input) {
    // Built-in items start at the 2nd character: one letter is too noisy.
    final local = input.length >= 2 ? _local() : const <CompletionItem>[];
    return mergeCompletions(
      input: input,
      server: _items,
      local: local,
      matches: LspPrompt.matches,
    ).map(LspPrompt.new).toList();
  }

  void _fetch(LspClient c, LspPosition pos, String? trigger) {
    final gen = ++_gen;
    unawaited(
      c
          .completion(_uri, pos, triggerChar: trigger)
          .then((items) {
            if (gen != _gen) return; // cursor moved to another word meanwhile
            _items = items;
            final v = visible;
            if (v != null) {
              final prompts = _filtered(_lastInput);
              if (prompts.isNotEmpty) {
                v.value = CodeAutocompleteEditingValue(input: _lastInput, prompts: prompts, index: 0);
              }
            }
          })
          .catchError((Object _) {}),
    );
  }

  /// Drop the cache (after the document changed outside typing).
  void invalidate() {
    _line = -1;
    _gen++;
    _wordsAt = DateTime.fromMillisecondsSinceEpoch(0);
  }
}

/// Completion popup list.
class LspCompletionView extends StatefulWidget implements PreferredSizeWidget {
  final ValueNotifier<CodeAutocompleteEditingValue> notifier;
  final ValueChanged<CodeAutocompleteResult> onSelected;
  final LspPromptsBuilder builder;

  const LspCompletionView({super.key, required this.notifier, required this.onSelected, required this.builder});

  @override
  Size get preferredSize => Size(280, (notifier.value.prompts.length.clamp(1, 7) * 34.0) + 4);

  @override
  State<LspCompletionView> createState() => _LspCompletionViewState();
}

class _LspCompletionViewState extends State<LspCompletionView> {
  @override
  void initState() {
    super.initState();
    widget.builder.visible = widget.notifier;
    widget.notifier.addListener(_changed);
  }

  @override
  void dispose() {
    widget.notifier.removeListener(_changed);
    if (identical(widget.builder.visible, widget.notifier)) widget.builder.visible = null;
    super.dispose();
  }

  void _changed() => setState(() {});

  static const _kindIcons = <int, IconData>{
    2: Icons.functions,
    3: Icons.functions,
    4: Icons.build_circle_outlined,
    5: Icons.label_outline,
    6: Icons.data_object,
    7: Icons.category_outlined,
    8: Icons.account_tree_outlined,
    9: Icons.inventory_2_outlined,
    10: Icons.tune,
    13: Icons.format_list_numbered,
    14: Icons.key,
    15: Icons.short_text,
    22: Icons.view_agenda_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final v = widget.notifier.value;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints.loose(widget.preferredSize),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black54)],
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 2),
        itemCount: v.prompts.length,
        itemExtent: 34,
        itemBuilder: (_, i) {
          final p = v.prompts[i];
          final item = p is LspPrompt ? p.item : null;
          return InkWell(
            onTap: () => widget.onSelected(v.copyWith(index: i).autocomplete),
            child: Container(
              color: i == v.index ? scheme.primary.withValues(alpha: 0.25) : null,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Icon(_kindIcons[item?.kind] ?? Icons.text_fields, size: 15, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      p.word,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                    ),
                  ),
                  if (item?.detail != null)
                    Flexible(
                      child: Text(
                        item!.detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Colors.white54),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Color severityColor(DiagnosticSeverity s) => switch (s) {
  DiagnosticSeverity.error => const Color(0xFFF14C4C),
  DiagnosticSeverity.warning => const Color(0xFFCCA700),
  DiagnosticSeverity.information => const Color(0xFF3794FF),
  DiagnosticSeverity.hint => const Color(0xFF8A8A8A),
};

/// Gutter strip painting a colored bar on lines that have diagnostics
/// (most severe wins). Only visible lines are painted.
class DiagnosticGutter extends StatelessWidget {
  final CodeIndicatorValueNotifier notifier;
  final ValueListenable<List<Diagnostic>> diagnostics;
  const DiagnosticGutter({super.key, required this.notifier, required this.diagnostics});

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: 4, child: CustomPaint(painter: _GutterPainter(notifier, diagnostics)));
}

class _GutterPainter extends CustomPainter {
  final CodeIndicatorValueNotifier notifier;
  final ValueListenable<List<Diagnostic>> diagnostics;
  _GutterPainter(this.notifier, this.diagnostics) : super(repaint: Listenable.merge([notifier, diagnostics]));

  @override
  void paint(Canvas canvas, Size size) {
    final value = notifier.value;
    final diags = diagnostics.value;
    if (value == null || diags.isEmpty) return;
    final worst = <int, DiagnosticSeverity>{};
    for (final d in diags) {
      final l = d.range.start.line;
      final cur = worst[l];
      if (cur == null || d.severity.index < cur.index) worst[l] = d.severity;
    }
    for (final p in value.paragraphs) {
      final s = worst[p.index];
      if (s == null) continue;
      canvas.drawRect(Rect.fromLTWH(0, p.top, size.width, p.height), Paint()..color = severityColor(s));
    }
  }

  @override
  bool shouldRepaint(_GutterPainter old) => old.notifier != notifier || old.diagnostics != diagnostics;
}
