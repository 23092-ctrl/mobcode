import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/run/problem_matcher.dart';

String _run(String cmd, String dir) {
  final r = Process.runSync('sh', ['-c', cmd], workingDirectory: dir);
  return '${r.stdout}${r.stderr}';
}

bool onPath(String c) => Process.runSync('sh', ['-c', 'command -v $c']).exitCode == 0;

void main() {
  test('formats of the main toolchains', () {
    const out = '''
\x1b[1msrc/main.c:12:5: \x1b[31merror:\x1b[0m use of undeclared identifier 'x'
src/util.h:3:1: warning: no newline at end of file [-Wnewline-eof]
error[E0308]: mismatched types
  --> src/main.rs:7:18
   |
src/app.ts(4,7): error TS2322: Type 'string' is not assignable to type 'number'.
Traceback (most recent call last):
  File "/p/app.py", line 9, in <module>
    main()
  File "/p/app.py", line 5, in main
    1/0
ZeroDivisionError: division by zero
PHP Parse error:  syntax error, unexpected token "}" in /p/public/index.php on line 14
Warning: Undefined variable \$name in /p/src/Greeter.php on line 8
[ERROR] /p/src/main/java/App.java:[10,9] cannot find symbol
TypeError: Cannot read properties of undefined (reading 'x')
    at handler (/p/server.js:21:13)
    at /p/node_modules/express/lib/router.js:1:1
./main.go:8:2: undefined: fmtt
lib/main.dart:3:10: Error: Expected ';' after this.
''';
    final p = parseProblems(out);
    String fmt(BuildProblem x) => '${x.path}:${x.line}:${x.column}:${x.severity.name}';
    expect(p.map(fmt), [
      'src/main.c:12:5:error',
      'src/util.h:3:1:warning',
      'src/main.rs:7:18:error',
      'src/app.ts:4:7:error',
      '/p/app.py:5:0:error',
      '/p/public/index.php:14:0:error',
      '/p/src/Greeter.php:8:0:warning',
      '/p/src/main/java/App.java:10:9:error',
      '/p/server.js:21:13:error',
      './main.go:8:2:error',
      'lib/main.dart:3:10:error',
    ]);
    expect(p[2].message, 'mismatched types[E0308]');
    expect(p[3].message, startsWith('TS2322: Type'));
    expect(p[4].message, 'ZeroDivisionError: division by zero', reason: 'innermost frame');
    expect(p[5].message, startsWith('Parse error: syntax error'));
  });

  test('ordinary output is not taken for errors', () {
    expect(parseProblems('Listening on http://0.0.0.0:8000\nBuild OK: 3 files\nTime: 12:30:01\nnote: all good'), isEmpty);
  });

  test('real compiler and interpreter output', () {
    final dir = Directory.systemTemp.createTempSync('mobcode-pm');
    addTearDown(() => dir.deleteSync(recursive: true));
    if (onPath('cc')) {
      File('${dir.path}/bad.c').writeAsStringSync('int main(void) {\n  return y;\n}\n');
      final p = parseProblems(_run('cc -c bad.c -o /dev/null', dir.path));
      expect(p.first.path, 'bad.c');
      expect(p.first.line, 2);
      expect(p.first.severity, DiagnosticSeverity.error);
    }
    if (onPath('python3')) {
      File('${dir.path}/bad.py').writeAsStringSync('def f():\n    return 1 / 0\nf()\n');
      final p = parseProblems(_run('python3 bad.py', dir.path));
      expect(p.single.line, 2);
      expect(p.single.message, contains('ZeroDivisionError'));
    }
    if (onPath('php')) {
      File('${dir.path}/bad.php').writeAsStringSync('<?php\nfunction f() {\n  echo "x"\n}\n');
      final p = parseProblems(_run('php bad.php', dir.path));
      expect(p.single.line, 4);
    }
  });
}
