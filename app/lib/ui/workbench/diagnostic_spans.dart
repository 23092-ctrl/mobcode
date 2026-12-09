import 'package:flutter/painting.dart';

import '../../lsp/lsp_client.dart';
import '../lsp_widgets.dart' show severityColor;
import '../theme/ide_theme.dart';

/// Column ranges of [line] covered by diagnostics: (start, end, color).
/// Multi-line ranges cover the rest of their first line, whole middle lines
/// and the start of their last line. A zero-width range underlines one
/// character so it stays visible (e.g. "missing ';'" at end of line).
List<(int, int, Color)> diagnosticRangesOnLine(List<Diagnostic> all, int line, int lineLength) {
  final out = <(int, int, Color)>[];
  for (final d in all) {
    final r = d.range;
    if (line < r.start.line || line > r.end.line) continue;
    var s = line == r.start.line ? r.start.character : 0;
    var e = line == r.end.line ? r.end.character : lineLength;
    s = s.clamp(0, lineLength);
    e = e.clamp(0, lineLength);
    if (e <= s) {
      if (lineLength == 0) continue;
      if (s >= lineLength) s = lineLength - 1;
      e = s + 1;
    }
    out.add((s, e, severityColor(d.severity)));
  }
  // Errors drawn last so they win where ranges overlap.
  out.sort((a, b) => _rank(b.$3) - _rank(a.$3));
  return out;
}

int _rank(Color c) => c == Ide.error ? 0 : (c == Ide.warning ? 1 : 2);


/// The highlighted [span] of one line with wavy underlines added on
/// [ranges] (syntax colours are kept: leaves are split, never restyled).
TextSpan underlineRanges(TextSpan span, List<(int, int, Color)> ranges) => restyleRanges(span, [
  for (final (s, e, c) in ranges)
    (
      s,
      e,
      (TextStyle st) => st.copyWith(
        decoration: TextDecoration.underline,
        decorationStyle: TextDecorationStyle.wavy,
        decorationColor: c,
        decorationThickness: 1.6,
      ),
    ),
]);

/// Applies style changes to column ranges of a highlighted line. Later
/// ranges are applied on top of earlier ones; the text never changes (so
/// cursor columns stay exact).
TextSpan restyleRanges(TextSpan span, List<(int, int, TextStyle Function(TextStyle))> ranges) {
  if (ranges.isEmpty) return span;
  final leaves = <(String, TextStyle?)>[];
  void walk(InlineSpan s, TextStyle? inherited) {
    if (s is! TextSpan) return;
    final style = inherited == null ? s.style : inherited.merge(s.style);
    if (s.text != null && s.text!.isNotEmpty) leaves.add((s.text!, style));
    for (final c in s.children ?? const <InlineSpan>[]) {
      walk(c, style);
    }
  }

  walk(span, null);
  // Which ranges cover column i (bitmask fits: a line has few ranges).
  List<int> at(int i) => [
    for (var k = 0; k < ranges.length; k++)
      if (i >= ranges[k].$1 && i < ranges[k].$2) k,
  ];

  final out = <TextSpan>[];
  var offset = 0;
  for (final (text, style) in leaves) {
    var start = 0;
    while (start < text.length) {
      final cover = at(offset + start);
      var end = start + 1;
      while (end < text.length && _same(at(offset + end), cover)) {
        end++;
      }
      var st = style ?? const TextStyle();
      for (final k in cover) {
        st = ranges[k].$3(st);
      }
      out.add(TextSpan(text: text.substring(start, end), style: cover.isEmpty ? style : st));
      start = end;
    }
    offset += text.length;
  }
  return TextSpan(children: out);
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final _colorLiteral = RegExp(
  r'#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})\b|\b(?:rgba?|hsla?)\(\s*[\d.]+%?\s*[, ]\s*[\d.]+%?\s*[, ]\s*[\d.]+%?(?:\s*[,/]\s*[\d.]+%?)?\s*\)',
);

/// CSS colour literals of a line: (start, end, colour).
List<(int, int, Color)> colorLiterals(String line) {
  final out = <(int, int, Color)>[];
  for (final m in _colorLiteral.allMatches(line)) {
    final c = parseCssColor(m[0]!);
    if (c != null) out.add((m.start, m.end, c));
  }
  return out;
}

Color? parseCssColor(String s) {
  if (s.startsWith('#')) {
    var h = s.substring(1);
    if (h.length == 3 || h.length == 4) h = h.split('').map((c) => '$c$c').join();
    if (h.length == 6) h = '${h}ff';
    final v = int.tryParse(h, radix: 16);
    if (v == null || h.length != 8) return null;
    // CSS is RRGGBBAA, Flutter is AARRGGBB.
    return Color(((v & 0xff) << 24) | (v >> 8));
  }
  final nums = RegExp(r'[\d.]+%?').allMatches(s).map((m) => m[0]!).toList();
  if (nums.length < 3) return null;
  double n(String x, double scale) => x.endsWith('%') ? double.parse(x.substring(0, x.length - 1)) / 100 * scale : double.parse(x);
  final alpha = nums.length > 3 ? (nums[3].endsWith('%') ? n(nums[3], 1) : double.parse(nums[3])) : 1.0;
  if (s.startsWith('rgb')) {
    return Color.fromARGB(
      (alpha.clamp(0, 1) * 255).round(),
      n(nums[0], 255).clamp(0, 255).round(),
      n(nums[1], 255).clamp(0, 255).round(),
      n(nums[2], 255).clamp(0, 255).round(),
    );
  }
  final hue = double.parse(nums[0].replaceAll('%', '')) % 360;
  return HSLColor.fromAHSL(alpha.clamp(0, 1).toDouble(), hue, n(nums[1], 1).clamp(0, 1), n(nums[2], 1).clamp(0, 1)).toColor();
}

/// Shows each colour literal on its own colour (readable text on top).
List<(int, int, TextStyle Function(TextStyle))> colorSwatchRanges(String line) => [
  for (final (s, e, c) in colorLiterals(line))
    (
      s,
      e,
      (TextStyle st) => st.copyWith(
        backgroundColor: c,
        color: c.a < 0.4 ? null : (c.computeLuminance() > 0.45 ? const Color(0xFF111111) : const Color(0xFFFFFFFF)),
      ),
    ),
];
