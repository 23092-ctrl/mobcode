/// Settings of `.editorconfig` that an editor applies (https://editorconfig.org).
class EditorConfig {
  final bool? tabs; // indent_style
  final int? indentSize; // indent_size / tab_width
  final bool trimTrailingWhitespace;
  final bool? insertFinalNewline;
  final String? endOfLine; // lf | crlf
  const EditorConfig({this.tabs, this.indentSize, this.trimTrailingWhitespace = false, this.insertFinalNewline, this.endOfLine});

  static const none = EditorConfig();
}

/// Glob of a section header → RegExp (`*`, `**`, `?`, `{a,b}`, `{1..3}`, `[abc]`).
RegExp _globToRegExp(String glob) {
  final b = StringBuffer('^');
  var i = 0;
  var braces = 0;
  while (i < glob.length) {
    final c = glob[i];
    if (c == '*') {
      if (i + 1 < glob.length && glob[i + 1] == '*') {
        b.write('.*');
        i += 2;
        continue;
      }
      b.write('[^/]*');
    } else if (c == '?') {
      b.write('[^/]');
    } else if (c == '{') {
      final close = glob.indexOf('}', i);
      final inner = close > i ? glob.substring(i + 1, close) : '';
      final range = RegExp(r'^(-?\d+)\.\.(-?\d+)$').firstMatch(inner);
      if (range != null) {
        final a = int.parse(range[1]!), z = int.parse(range[2]!);
        b.write('(?:${[for (var n = a; n <= z; n++) n].join('|')})');
        i = close + 1;
        continue;
      }
      b.write('(?:');
      braces++;
    } else if (c == '}' && braces > 0) {
      b.write(')');
      braces--;
    } else if (c == ',' && braces > 0) {
      b.write('|');
    } else if (c == '[') {
      final close = glob.indexOf(']', i);
      if (close > i) {
        b.write('[${glob.substring(i + 1, close).replaceFirst('!', '^')}]');
        i = close + 1;
        continue;
      }
      b.write(r'\[');
    } else {
      b.write(RegExp.escape(c));
    }
    i++;
  }
  b.write(r'$');
  return RegExp(b.toString());
}

/// Settings for [relPath] (relative to the folder of the `.editorconfig`),
/// later sections overriding earlier ones, as the spec says.
EditorConfig resolveEditorConfig(String content, String relPath) {
  final props = <String, String>{};
  bool? active;
  final name = relPath.split('/').last;
  for (final raw in content.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      var glob = line.substring(1, line.length - 1);
      final target = glob.contains('/') ? relPath : name;
      if (glob.startsWith('/')) glob = glob.substring(1);
      active = _globToRegExp(glob).hasMatch(target);
      continue;
    }
    final eq = line.indexOf('=');
    if (eq <= 0 || active != true) continue;
    props[line.substring(0, eq).trim().toLowerCase()] = line.substring(eq + 1).trim().toLowerCase();
  }
  final style = props['indent_style'];
  final size = props['indent_size'] == 'tab' ? props['tab_width'] : (props['indent_size'] ?? props['tab_width']);
  return EditorConfig(
    tabs: style == null ? null : style == 'tab',
    indentSize: int.tryParse(size ?? ''),
    trimTrailingWhitespace: props['trim_trailing_whitespace'] == 'true',
    insertFinalNewline: switch (props['insert_final_newline']) {
      'true' => true,
      'false' => false,
      _ => null,
    },
    endOfLine: props['end_of_line'],
  );
}

/// Text as it must be saved under [c].
String applyEditorConfigOnSave(String text, EditorConfig c) {
  var out = text;
  if (c.trimTrailingWhitespace) out = out.split('\n').map((l) => l.replaceFirst(RegExp(r'[ \t]+$'), '')).join('\n');
  if (c.insertFinalNewline == true && out.isNotEmpty && !out.endsWith('\n')) out = '$out\n';
  if (c.insertFinalNewline == false) out = out.replaceFirst(RegExp(r'\n+$'), '');
  return out;
}
