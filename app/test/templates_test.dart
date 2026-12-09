import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/workspace/templates.dart';
import 'package:path/path.dart' as p;

Future<Directory> materialize(ProjectTemplate t, String name) async {
  final dir = await Directory.systemTemp.createTemp('mobcode-tpl');
  for (final MapEntry(key: rel, value: content) in t.render(name).entries) {
    final f = File(p.join(dir.path, rel));
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
  }
  return dir;
}

ProjectTemplate tpl(String id) => projectTemplates.firstWhere((t) => t.id == id);

void main() {
  final reg = PluginRegistry()
    ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);

  test('every template renders, entry exists, JSON manifests parse, package names are valid', () async {
    for (final t in projectTemplates) {
      final dir = await materialize(t, 'Mon-App 2');
      addTearDown(() => dir.delete(recursive: true));
      expect(File(p.join(dir.path, t.entry)).existsSync(), isTrue, reason: '${t.id}: entry ${t.entry}');
      final pkg = File(p.join(dir.path, 'package.json'));
      if (pkg.existsSync()) {
        final name = (jsonDecode(pkg.readAsStringSync()) as Map)['name'] as String;
        expect(name, matches(RegExp(r'^[a-z0-9_.-]+$')), reason: '${t.id}: npm name');
      }
      for (final f in dir.listSync(recursive: true).whereType<File>()) {
        expect(f.readAsStringSync(), isNot(contains('{{')), reason: '${t.id}: unrendered placeholder in ${f.path}');
      }
    }
  });

  test('templates are recognized by the right plugins (tasks available in Run)', () async {
    const expectations = {
      'cmake-cpp': ['cmake', 'cpp-quality'],
      'java-maven': ['maven'],
      'ts-node': ['eslint', 'typescript', 'javascript'],
      'django': ['django', 'python'],
      'godot': ['godot'],
      'react': ['react'],
      'node': ['express'],
      'flutter': ['flutter'],
      'rust': ['rust', 'rust-quality'],
      'go': ['go', 'go-quality'],
      'claude-agent': ['anthropic-sdk', 'python', 'claude-code'],
      'mcp-server-ts': ['mcp-server', 'typescript'],
      'phaser-game': ['phaser', 'javascript'],
      'avr-blink': ['make'],
      'mkdocs-docs': ['mkdocs'],
      'php-web': ['php', 'composer', 'phpunit'],
    };
    for (final MapEntry(key: id, value: wanted) in expectations.entries) {
      final dir = await materialize(tpl(id), 'demo');
      addTearDown(() => dir.delete(recursive: true));
      final found = (await reg.detectProject(dir.path)).map((m) => m.id).toList();
      expect(found, containsAll(wanted), reason: '$id detected $found');
    }
  });

  test('C++ CMake template really builds and its tests pass', () async {
    final dir = await materialize(tpl('cmake-cpp'), 'demo');
    addTearDown(() => dir.delete(recursive: true));
    final steps = reg['cmake']!;
    final configure = steps.prepare.single.run;
    final build = steps.tasks.firstWhere((t) => t.id == 'build').command;
    final test = steps.tasks.firstWhere((t) => t.id == 'test').command;
    for (final cmd in [configure, build, test]) {
      final r = await Process.run('sh', ['-c', cmd], workingDirectory: dir.path);
      expect(r.exitCode, 0, reason: '$cmd\n${r.stdout}\n${r.stderr}');
    }
    expect(File(p.join(dir.path, 'compile_commands.json')).existsSync(), isTrue, reason: 'clangd sees the whole project');
    final run = await Process.run(p.join(dir.path, 'build', 'demo'), []);
    expect(run.stdout, contains('Bonjour, demo !'));
  }, skip: Process.runSync('sh', ['-c', 'command -v cmake && command -v ninja']).exitCode == 0 ? false : 'cmake/ninja absent');
}
