@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/lsp/lsp_manager.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:mobcode/workspace/projects.dart';
import 'package:path/path.dart' as p;
import 'package:mobcode/l10n.dart';

/// End-to-end against real language servers, through the same LspManager the
/// editor uses (local transport). Skipped when the server is not installed.
PluginRegistry bundled() =>
    PluginRegistry()..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);

bool onPath(String cmd) => Process.runSync('sh', ['-c', 'command -v $cmd']).exitCode == 0;

Future<List<Diagnostic>> waitDiagnostics(LspClient c, String uri, bool Function(List<Diagnostic>) ok) async {
  final done = Completer<List<Diagnostic>>();
  void check() {
    final d = c.diagnostics.value[uri];
    if (d != null && ok(d) && !done.isCompleted) done.complete(d);
  }

  c.diagnostics.addListener(check);
  check();
  try {
    return await done.future.timeout(const Duration(seconds: 60));
  } finally {
    c.diagnostics.removeListener(check);
  }
}

Future<(LspManager, LspClient, String, String)> start(String langId, String file, String text) async {
  final dir = await Directory.systemTemp.createTemp('mobcode-lsp');
  addTearDown(() => dir.delete(recursive: true));
  final path = p.join(dir.path, file);
  File(path).writeAsStringSync(text);
  final fs = LocalFs(dir.path);
  final project = Project(id: 't', name: 't', localPath: dir.path, lastOpened: DateTime.now());
  final mgr = LspManager(project, fs);
  addTearDown(mgr.dispose);
  final client = await mgr.clientFor(bundled()[langId]!, path);
  expect(client, isNotNull, reason: '${mgr.status.value[langId]?.message}');
  final uri = fileUri(fs, path);
  client!.didOpen(uri, text);
  return (mgr, client, uri, path);
}

void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  test(
    'clangd: diagnostics, fix → clean, completion, definition',
    () async {
      const src =
          '#include <stdio.h>\n'
          'int square(int v) { return v * v; }\n'
          'int main(void) {\n'
          '  int r = square(3);\n'
          '  undeclared_thing = 1;\n'
          '  pri\n'
          '  return r;\n'
          '}\n';
      final (_, c, uri, _) = await start('c', 'main.c', src);
      expect(c.supportsDefinition, isTrue);

      final diags = await waitDiagnostics(c, uri, (d) => d.any((x) => x.message.contains('undeclared_thing')));
      final err = diags.firstWhere((x) => x.message.contains('undeclared_thing'));
      expect(err.severity, DiagnosticSeverity.error);
      expect(err.range.start.line, 4);

      final completions = await c.completion(uri, const LspPosition(5, 5));
      expect(completions.map((i) => i.label.trim()), anyElement(startsWith('printf')));

      final defs = await c.definition(uri, const LspPosition(3, 11)); // on "square"
      expect(defs, isNotEmpty);
      expect(defs.first.uri, uri);
      expect(defs.first.range.start.line, 1);

      // Fix the code: the server must publish a clean set after didChange.
      c.didChange(uri, src.replaceFirst('  undeclared_thing = 1;\n', '').replaceFirst('  pri\n', ''));
      await waitDiagnostics(c, uri, (d) => d.where((x) => x.severity == DiagnosticSeverity.error).isEmpty);
    },
    skip: onPath('clangd') ? false : 'clangd not installed',
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'dart analysis server: diagnostics and hover',
    () async {
      const src =
          'int add(int a, int b) => a + b;\n'
          'void main() {\n'
          '  String s = add(1, 2);\n'
          '  print(s);\n'
          '}\n';
      final (_, c, uri, _) = await start('dart', 'main.dart', src);
      final diags = await waitDiagnostics(c, uri, (d) => d.any((x) => x.severity == DiagnosticSeverity.error));
      expect(diags.first.range.start.line, 2);
      final hover = await c.hover(uri, const LspPosition(0, 5)); // on "add"
      expect(hover, contains('add'));
    },
    skip: onPath('dart') ? false : 'dart not installed',
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('missing server binary reports how to install it', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-lsp');
    addTearDown(() => dir.delete(recursive: true));
    final reg = bundled();
    final mgr = LspManager(
      Project(id: 't', name: 't', localPath: dir.path, lastOpened: DateTime.now()),
      LocalFs(dir.path),
    );
    // Pretend the server is a command that does not exist.
    final fake = reg['python']!;
    final client = await mgr.clientFor(
      fake.withLsp(command: 'definitely-not-installed-lsp', install: 'pip install x'),
      p.join(dir.path, 'a.py'),
    );
    expect(client, isNull);
    final st = mgr.status.value['python']!;
    expect(st.state, LspState.failed);
    expect(st.message, contains('introuvable'));
    expect(st.message, contains('pip install x'));
  });

  test('clangd: references, rename across the file, outline, workspace symbols', () async {
    const src = 'struct Point { int x; int y; };\n'
        'static int total = 0;\n'
        'int add(int a, int b) { return a + b; }\n'
        'int main(void) {\n'
        '  total = add(1, 2);\n'
        '  total = add(total, 3);\n'
        '  return total;\n'
        '}\n';
    final (_, c, uri, _) = await start('c', 'calc.c', src);
    await waitDiagnostics(c, uri, (_) => true);
    expect(c.supportsReferences && c.supportsRename && c.supportsDocumentSymbols, isTrue);

    final refs = await c.references(uri, const LspPosition(2, 5)); // "add"
    expect(refs.map((r) => r.range.start.line).toSet(), {2, 4, 5});

    final edit = await c.rename(uri, const LspPosition(2, 5), 'sum');
    final renamed = applyTextEdits(src, edit[uri]!);
    expect(renamed, contains('int sum(int a, int b)'));
    expect('sum('.allMatches(renamed).length, 3);
    expect(renamed, isNot(contains('add(')));

    final outline = await c.documentSymbols(uri);
    expect(outline.map((x) => x.name), containsAll(['Point', 'x', 'y', 'total', 'add', 'main']));
    expect(outline.firstWhere((x) => x.name == 'x').depth, 1, reason: 'field nested in struct');

    final ws = await c.workspaceSymbols('add');
    expect(ws.map((x) => x.name), contains('add'));
  }, skip: onPath('clangd') ? false : 'clangd not installed', timeout: const Timeout(Duration(minutes: 2)));

  test('clangd: quick fix for a missing include, parameter hints while typing a call', () async {
    const src = 'int main(void) {\n  printf("%d\\n", 42);\n  return 0;\n}\n';
    final (_, c, uri, _) = await start('c', 'fix.c', src);
    final diags = await waitDiagnostics(c, uri, (d) => d.any((x) => x.message.contains('printf')));
    expect(c.supportsCodeActions, isTrue);
    final diag = diags.firstWhere((x) => x.message.contains('printf'));
    expect(diag.raw, isNotNull, reason: 'raw JSON is sent back to the server');

    final actions = await c.codeActions(uri, diag.range, [diag]);
    final include = actions.firstWhere((a) => a.title.contains('stdio.h'), orElse: () => actions.first);
    expect(include.title, contains('stdio.h'));
    final resolved = await c.resolve(include);
    final fixed = applyTextEdits(src, resolved.edit![uri]!);
    expect(fixed, startsWith('#include <stdio.h>'));

    expect(c.signatureTriggers, contains('('));
    const typing = '#include <stdio.h>\nint add(int a, int b) { return a + b; }\nint main(void) {\n  add(1, \n}\n';
    c.didChange(uri, typing);
    final sig = await c.signatureHelp(uri, const LspPosition(3, 9));
    expect(sig, isNotNull);
    expect(sig!.label, contains('int a'));
    expect(sig.label.substring(sig.activeStart!, sig.activeEnd!), 'int b', reason: 'second argument is active');
  }, skip: onPath('clangd') ? false : 'clangd not installed', timeout: const Timeout(Duration(minutes: 2)));
}
