/// Replaces every match of [query] in [text]; returns the new text and the
/// number of replacements. With [regex], `$1`… / `${name}` refer to groups
/// and `$$` is a literal dollar.
(String, int) replaceInText(String text, String query, String replacement, {bool regex = false, bool caseSensitive = false}) {
  if (query.isEmpty) return (text, 0);
  final re = RegExp(regex ? query : RegExp.escape(query), caseSensitive: caseSensitive, multiLine: true);
  var n = 0;
  final out = text.replaceAllMapped(re, (m) {
    n++;
    if (!regex) return replacement;
    return replacement.replaceAllMapped(RegExp(r'\$(\$|\d+|\{(\w+)\})'), (g) {
      if (g[1] == r'$') return r'$';
      final name = g[2];
      if (name != null) return (m as RegExpMatch).namedGroup(name) ?? '';
      final i = int.parse(g[1]!);
      return i <= m.groupCount ? (m.group(i) ?? '') : g[0]!;
    });
  });
  return (out, n);
}
