import 'package:re_editor/re_editor.dart';

import '../../lsp/lsp_client.dart';
import 'emmet.dart';

/// Comments or uncomments [lines] with a line-comment [token] (`//`, `#`…),
/// like every desktop IDE: if all non-blank lines are commented they are
/// uncommented, otherwise the token goes at the block's common indentation.
List<String> toggleLineComment(List<String> lines, String token) {
  final content = [for (final l in lines) if (l.trim().isNotEmpty) l];
  if (content.isEmpty) return lines;
  final allCommented = content.every((l) => l.trimLeft().startsWith(token));
  if (allCommented) {
    return [
      for (final l in lines)
        if (l.trim().isEmpty)
          l
        else
          () {
            final i = l.indexOf(token);
            var after = i + token.length;
            if (after < l.length && l[after] == ' ') after++;
            return l.substring(0, i) + l.substring(after);
          }(),
    ];
  }
  final indent = content.map((l) => l.length - l.trimLeft().length).reduce((a, b) => a < b ? a : b);
  return [
    for (final l in lines) l.trim().isEmpty ? l : '${l.substring(0, indent)}$token ${l.substring(indent)}',
  ];
}

/// Lines covered by the selection (a selection ending at column 0 of the
/// next line does not include that line, as in VS Code).
(int, int) selectedLines(CodeLineSelection s) {
  var first = s.startIndex, last = s.endIndex;
  if (last > first && s.endOffset == 0) last--;
  return (first, last);
}

/// Replaces whole lines [first]..[last] with [replacement] as one undo step.
void replaceLines(CodeLineEditingController c, int first, int last, List<String> replacement) {
  c.replaceSelection(
    replacement.join('\n'),
    CodeLineSelection(baseIndex: first, baseOffset: 0, extentIndex: last, extentOffset: c.codeLines[last].text.length),
  );
}

void toggleCommentAtSelection(CodeLineEditingController c, String token) {
  final sel = c.selection;
  final (first, last) = selectedLines(sel);
  final lines = [for (var i = first; i <= last; i++) c.codeLines[i].text];
  final out = toggleLineComment(lines, token);
  replaceLines(c, first, last, out);
  // Keep the selection on the same lines.
  c.selection = first == last
      ? CodeLineSelection.collapsed(
          index: first,
          offset: (sel.extentOffset + out.first.length - lines.first.length).clamp(0, out.first.length),
        )
      : CodeLineSelection(baseIndex: first, baseOffset: 0, extentIndex: last, extentOffset: out.last.length);
}

void duplicateSelectedLines(CodeLineEditingController c) {
  final (first, last) = selectedLines(c.selection);
  final block = [for (var i = first; i <= last; i++) c.codeLines[i].text];
  final end = c.codeLines[last].text.length;
  c.replaceSelection('\n${block.join('\n')}', CodeLineSelection.collapsed(index: last, offset: end));
  final n = last - first + 1;
  c.selection = CodeLineSelection(
    baseIndex: first + n,
    baseOffset: 0,
    extentIndex: last + n,
    extentOffset: block.last.length,
  );
}

/// Applies LSP text edits to an open document as a single undo step: the
/// edits are merged into one replacement of the smallest changed region
/// (re_editor records each replaceSelection as its own undo entry).
void applyEditsToController(CodeLineEditingController c, List<(LspRange, String)> edits) =>
    setTextMinimal(c, applyTextEdits(_text(c), edits));

String _text(CodeLineEditingController c) => [for (var i = 0; i < c.lineCount; i++) c.codeLines[i].text].join('\n');

/// Replaces the document with [neu] by rewriting only the region that
/// differs: one undo step, and the view does not jump (formatting, fixes).
void setTextMinimal(CodeLineEditingController c, String neu) {
  final old = _text(c);
  if (neu == old) return;
  var p = 0;
  while (p < old.length && p < neu.length && old.codeUnitAt(p) == neu.codeUnitAt(p)) {
    p++;
  }
  var q = 0;
  while (q < old.length - p && q < neu.length - p && old.codeUnitAt(old.length - 1 - q) == neu.codeUnitAt(neu.length - 1 - q)) {
    q++;
  }
  (int, int) pos(int offset) {
    var line = 0, start = 0;
    for (var i = 0; i < offset; i++) {
      if (old.codeUnitAt(i) == 10) {
        line++;
        start = i + 1;
      }
    }
    return (line, offset - start);
  }

  final keep = c.selection;
  final (sl, sc) = pos(p);
  final (el, ec) = pos(old.length - q);
  c.replaceSelection(
    neu.substring(p, neu.length - q),
    CodeLineSelection(baseIndex: sl, baseOffset: sc, extentIndex: el, extentOffset: ec),
  );
  final l = keep.extentIndex.clamp(0, c.lineCount - 1);
  c.selection = CodeLineSelection.collapsed(index: l, offset: keep.extentOffset.clamp(0, c.codeLines[l].text.length));
}

/// Expands the Emmet abbreviation left of the cursor; false if there is none.
bool expandEmmetAtCursor(CodeLineEditingController c, {String unit = '  '}) {
  final sel = c.selection;
  if (!sel.isCollapsed) return false;
  final line = c.codeLines[sel.extentIndex].text;
  final col = sel.extentOffset.clamp(0, line.length);
  final abbr = emmetAbbreviation(line.substring(0, col));
  if (abbr == null) return false;
  final indent = RegExp(r'^[ \t]*').firstMatch(line)!.group(0)!;
  final html = expandEmmet(abbr, indent: indent, unit: unit);
  if (html == null) return false;
  final caret = html.indexOf('|');
  final text = html.replaceFirst('|', '');
  final start = col - abbr.length;
  c.replaceSelection(
    text,
    CodeLineSelection(baseIndex: sel.extentIndex, baseOffset: start, extentIndex: sel.extentIndex, extentOffset: col),
  );
  final before = text.substring(0, caret).split('\n');
  final l = sel.extentIndex + before.length - 1;
  final o = before.length == 1 ? start + before.first.length : before.last.length;
  c.selection = CodeLineSelection.collapsed(index: l, offset: o);
  return true;
}
