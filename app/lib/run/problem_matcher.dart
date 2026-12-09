import '../lsp/lsp_client.dart' show DiagnosticSeverity;

/// An error or warning printed by a compiler, interpreter or test runner.
class BuildProblem {
  final String path; // as printed (absolute, or relative to the task's cwd)
  final int line; // 1-based
  final int column; // 1-based, 0 = unknown
  final DiagnosticSeverity severity;
  final String message;
  const BuildProblem(this.path, this.line, this.column, this.severity, this.message);

  @override
  bool operator ==(Object other) =>
      other is BuildProblem && other.path == path && other.line == line && other.column == column && other.message == message;
  @override
  int get hashCode => Object.hash(path, line, column, message);
  @override
  String toString() => '$path:$line:$column ${severity.name} $message';
}

final _ansi = RegExp(r'\x1b\[[0-9;?]*[ -/]*[@-~]');

DiagnosticSeverity _sev(String s) {
  final l = s.toLowerCase();
  if (l.contains('warn') || l.contains('deprecated') || l.contains('notice')) return DiagnosticSeverity.warning;
  if (l.contains('note') || l.contains('info') || l.contains('hint')) return DiagnosticSeverity.information;
  return DiagnosticSeverity.error;
}

// file:line:col: error: msg (gcc, clang, Go, Dart, Swift, Zig, Nim, shellcheck -f gcc…)
final _gnu = RegExp(
  r'^([^\s:][^:\n]*?\.[A-Za-z0-9+]+):(\d+):(?:(\d+):)?\s*(fatal error|error|warning|note|Error|Warning|Context)?:?\s*(.+)$',
);
// file(line,col): error TS1234: msg (tsc, MSBuild/C#)
final _paren = RegExp(r'^([^\s(][^(\n]*?\.[A-Za-z0-9]+)\((\d+),(\d+)\):\s*(error|warning|info)\s*([A-Z]*\d*)?:?\s*(.+)$');
// rustc / cargo: "error[E0308]: msg" then " --> file:line:col"
final _rustHead = RegExp(r'^(error|warning)(\[[A-Z0-9]+\])?:\s*(.+)$');
final _rustLoc = RegExp(r'^\s*-->\s*([^\s:][^:\n]*):(\d+):(\d+)');
// Python traceback: '  File "x.py", line 12, in f' … last line "XError: msg"
final _pyFrame = RegExp(r'^\s*File "([^"]+)", line (\d+)');
final _pyError = RegExp(r'^([A-Za-z_][\w.]*(?:Error|Exception|Warning|Interrupt)|SyntaxError|IndentationError):\s*(.*)$');
// PHP: "PHP Parse error:  syntax error, … in /p/x.php on line 3"
final _php = RegExp(r'^(?:PHP )?(Parse error|Fatal error|Warning|Notice|Deprecated)\s*:\s*(.+?) in (\S+\.php) on line (\d+)');
// javac / Maven: "[ERROR] /p/App.java:[12,5] msg" or "App.java:12: error: msg"
final _maven = RegExp(r'^\[(ERROR|WARNING)\]\s+(\S+\.(?:java|kt|scala)):\[(\d+),(\d+)\]\s*(.+)$');
// Node / Deno stack top frame: "    at fn (/p/x.js:12:5)" after "TypeError: msg"
final _jsError = RegExp(r'^(\w*Error|Error):\s*(.+)$');
final _jsFrame = RegExp(r'^\s+at (?:.*? \()?((?:/|\./|[A-Za-z]:)[^():\s]+\.[cm]?[jt]sx?):(\d+):(\d+)\)?$');

/// Problems found in a task's [output] (ANSI colours ignored, duplicates and
/// node_modules / system frames dropped, at most [limit]).
List<BuildProblem> parseProblems(String output, {int limit = 200}) {
  final lines = output.replaceAll(_ansi, '').replaceAll('\r', '').split('\n');
  final out = <BuildProblem>[];
  final seen = <BuildProblem>{};
  void add(BuildProblem p) {
    if (p.path.contains('node_modules/') || p.path.startsWith('/usr/') || p.path.startsWith('<')) return;
    if (seen.add(p) && out.length < limit) out.add(p);
  }

  String? rustMsg;
  DiagnosticSeverity rustSev = DiagnosticSeverity.error;
  (String, int)? pyLast;
  String? jsMsg;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    Match? m;
    if ((m = _php.firstMatch(l)) != null) {
      add(BuildProblem(m![3]!, int.parse(m[4]!), 0, _sev(m[1]!), '${m[1]}: ${m[2]}'));
    } else if ((m = _maven.firstMatch(l)) != null) {
      add(BuildProblem(m![2]!, int.parse(m[3]!), int.parse(m[4]!), _sev(m[1]!), m[5]!));
    } else if ((m = _paren.firstMatch(l)) != null) {
      final code = m![5];
      add(BuildProblem(m[1]!, int.parse(m[2]!), int.parse(m[3]!), _sev(m[4]!), code == null || code.isEmpty ? m[6]! : '$code: ${m[6]}'));
    } else if ((m = _rustHead.firstMatch(l)) != null && !l.contains(' --> ')) {
      rustMsg = '${m![3]}${m[2] ?? ''}';
      rustSev = _sev(m[1]!);
    } else if ((m = _rustLoc.firstMatch(l)) != null && rustMsg != null) {
      add(BuildProblem(m![1]!, int.parse(m[2]!), int.parse(m[3]!), rustSev, rustMsg));
      rustMsg = null;
    } else if ((m = _pyFrame.firstMatch(l)) != null) {
      pyLast = (m![1]!, int.parse(m[2]!));
    } else if (pyLast != null && (m = _pyError.firstMatch(l)) != null) {
      add(BuildProblem(pyLast.$1, pyLast.$2, 0, _sev(m![1]!), '${m[1]}: ${m[2]}'));
      pyLast = null;
    } else if ((m = _jsError.firstMatch(l)) != null) {
      jsMsg = '${m![1]}: ${m[2]}';
    } else if (jsMsg != null && (m = _jsFrame.firstMatch(l)) != null) {
      add(BuildProblem(m![1]!, int.parse(m[2]!), int.parse(m[3]!), DiagnosticSeverity.error, jsMsg));
      jsMsg = null;
    } else if ((m = _gnu.firstMatch(l)) != null) {
      final kind = m![4];
      // "file:12: something" without a kind is too vague unless it's a source file.
      if (kind == null && !RegExp(r'\.(c|cc|cpp|cxx|h|hpp|go|dart|swift|zig|sh|java|kt|py|rb|php|lua|ts|js)$').hasMatch(m[1]!)) {
        continue;
      }
      add(BuildProblem(m[1]!, int.parse(m[2]!), int.tryParse(m[3] ?? '') ?? 0, kind == null ? DiagnosticSeverity.error : _sev(kind), m[5]!.trim()));
    }
  }
  return out;
}
