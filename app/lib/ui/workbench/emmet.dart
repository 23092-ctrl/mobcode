/// Emmet abbreviations for HTML-like files: `ul>li.item*3`, `div#app.card`,
/// `a[href=#]{Lien}`, `section>h2+p^footer`, `li.n$*3`, `!` (HTML5 page).
library;

const _void = {'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'source', 'track', 'wbr'};

/// Default child tag (`ul>.x` makes an `li`, `table>.r` a `tr`…).
const _implicit = {'ul': 'li', 'ol': 'li', 'table': 'tr', 'tbody': 'tr', 'thead': 'tr', 'tr': 'td', 'select': 'option', 'datalist': 'option'};

const _defaults = <String, String>{
  'a': 'href=""',
  'img': 'src="" alt=""',
  'link': 'rel="stylesheet" href=""',
  'script': 'src=""',
  'input': 'type="text"',
  'form': 'action=""',
  'label': 'for=""',
};

const _html5 = '''<!DOCTYPE html>
<html lang="fr">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Document</title>
</head>
<body>
  |
</body>
</html>''';

class _Node {
  String tag;
  String? id;
  final classes = <String>[];
  final attrs = <String>[];
  String? text;
  int count = 1;
  final children = <_Node>[];
  _Node(this.tag);
}

/// The abbreviation ending at the cursor in [lineBefore] (text left of the
/// cursor), or null. Stops at whitespace outside `{…}` / `[…]`.
String? emmetAbbreviation(String lineBefore) {
  var i = lineBefore.length;
  var brace = 0, bracket = 0;
  while (i > 0) {
    final c = lineBefore[i - 1];
    if (c == '}') brace++;
    if (c == '{') brace--;
    if (c == ']') bracket++;
    if (c == '[') bracket--;
    if (brace == 0 && bracket == 0 && (c == ' ' || c == '\t' || c == '<' || c == '>' && i == lineBefore.length)) break;
    i--;
  }
  final abbr = lineBefore.substring(i);
  if (abbr.isEmpty || abbr == '!' ) return abbr.isEmpty ? null : abbr;
  return RegExp(r'^[A-Za-z!.#\[][\w\-.#>+^*$@:\[\]="{}! ,/]*$').hasMatch(abbr) ? abbr : null;
}

/// Expands [abbr] into HTML indented with [indent] (one level = [unit]).
/// The first `|` marks the cursor. Returns null if it isn't an abbreviation.
String? expandEmmet(String abbr, {String indent = '', String unit = '  '}) {
  if (abbr == '!' || abbr == 'html:5') return _html5.split('\n').map((l) => '$indent$l').join('\n').trimLeft();
  final root = _Node('');
  try {
    _parse(abbr, root);
  } on FormatException {
    return null;
  }
  if (root.children.isEmpty) return null;
  final out = StringBuffer();
  var cursorPlaced = false;
  String num(String s, int n) => s.replaceAllMapped(RegExp(r'(\$+)'), (m) => '$n'.padLeft(m[1]!.length, '0'));

  void emit(_Node n, int depth, int index) {
    final pad = indent + unit * depth;
    final tag = n.tag;
    final parts = <String>[tag];
    if (n.id != null) parts.add('id="${num(n.id!, index)}"');
    if (n.classes.isNotEmpty) parts.add('class="${n.classes.map((c) => num(c, index)).join(' ')}"');
    final attrs = n.attrs.isEmpty && _defaults.containsKey(tag) ? [_defaults[tag]!] : n.attrs.map((a) => num(a, index));
    parts.addAll(attrs);
    var open = '<${parts.join(' ')}>';
    if (!cursorPlaced && open.contains('""')) {
      open = open.replaceFirst('""', '"|"');
      cursorPlaced = true;
    }
    if (_void.contains(tag)) {
      out.write('$pad$open');
      return;
    }
    final text = n.text == null ? '' : num(n.text!, index);
    if (n.children.isEmpty) {
      var inner = text;
      if (!cursorPlaced && inner.isEmpty) {
        inner = '|';
        cursorPlaced = true;
      }
      out.write('$pad$open$inner</$tag>');
      return;
    }
    out.write('$pad$open$text\n');
    _emitChildren(n, depth + 1, emit, out);
    out.write('\n$pad</$tag>');
  }

  _emitChildren(root, 0, emit, out);
  // The first line starts where the abbreviation was typed (already indented).
  var s = out.toString().substring(indent.length);
  if (!s.contains('|')) s = '$s|';
  return s;
}

void _emitChildren(_Node parent, int depth, void Function(_Node, int, int) emit, StringBuffer out) {
  var first = true;
  for (final c in parent.children) {
    for (var k = 1; k <= c.count; k++) {
      if (!first) out.write('\n');
      first = false;
      emit(c, depth, k);
    }
  }
}

void _parse(String s, _Node root) {
  final stack = <_Node>[root];
  var i = 0;
  _Node? last;
  while (i < s.length) {
    final c = s[i];
    if (c == '>') {
      if (last == null) throw const FormatException();
      stack.add(last);
      i++;
    } else if (c == '+') {
      i++;
    } else if (c == '^') {
      if (stack.length > 1) stack.removeLast();
      i++;
    } else {
      final parent = stack.last;
      final (node, next) = _element(s, i, _implicit[parent.tag] ?? 'div');
      parent.children.add(node);
      last = node;
      i = next;
    }
  }
}

(_Node, int) _element(String s, int i, String implicitTag) {
  final m = RegExp(r'[A-Za-z][\w\-:]*').matchAsPrefix(s, i);
  final n = _Node(m?.group(0) ?? implicitTag);
  if (m != null) i = m.end;
  while (i < s.length) {
    final c = s[i];
    if (c == '#' || c == '.') {
      final v = RegExp(r'[\w\-$@]+').matchAsPrefix(s, i + 1);
      if (v == null) throw const FormatException();
      c == '#' ? n.id = v.group(0) : n.classes.add(v.group(0)!);
      i = v.end;
    } else if (c == '[') {
      final close = s.indexOf(']', i);
      if (close < 0) throw const FormatException();
      for (final a in RegExp(r'([\w\-:@]+)(?:=("[^"]*"|[^\s\]]*))?').allMatches(s.substring(i + 1, close))) {
        final v = a[2];
        n.attrs.add(v == null ? '${a[1]}=""' : '${a[1]}="${v.replaceAll('"', '')}"');
      }
      i = close + 1;
    } else if (c == '{') {
      final close = s.indexOf('}', i);
      if (close < 0) throw const FormatException();
      n.text = s.substring(i + 1, close);
      i = close + 1;
    } else if (c == '*') {
      final v = RegExp(r'\d+').matchAsPrefix(s, i + 1);
      if (v == null) throw const FormatException();
      n.count = int.parse(v.group(0)!).clamp(1, 500);
      i = v.end;
    } else {
      break;
    }
  }
  return (n, i);
}

/// Languages where Emmet makes sense.
bool emmetApplies(String? languageId, String path) =>
    const {'html', 'vue-sfc', 'svelte-sfc', 'php', 'xml'}.contains(languageId) ||
    path.endsWith('.jsx') ||
    path.endsWith('.tsx');
