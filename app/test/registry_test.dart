import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/core/native_core.dart';
import 'package:mobcode/plugins/plugin.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/run/runner.dart';
import 'package:path/path.dart' as p;

PluginRegistry bundled() {
  final r = PluginRegistry();
  r.addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
  return r;
}

TaskSpec task(String cmd, [String scope = 'project']) => TaskSpec(id: 't', label: 'T', command: cmd, scope: scope);

void main() {
  test('bundled catalog loads without errors and resolves every task', () {
    final r = bundled();
    expect(r.errors, isEmpty);
    expect(r.length, greaterThanOrEqualTo(60));
    for (final m in r.all) {
      for (final e in m.extends_) {
        expect(r[e]?.kind, PluginKind.language, reason: '${m.id} extends $e');
      }
      for (final t in m.tasks) {
        expect(() => resolveTask(m.id, t, '/w', '/w/src/a.x'), returnsNormally, reason: '${m.id}:${t.id}');
      }
    }
  });

  test('language resolution: filename, longest extension, case', () {
    final r = bundled();
    expect(r.languageFor('lib/main.dart')?.id, 'dart');
    expect(r.languageFor('/x/Dockerfile')?.id, 'dockerfile');
    expect(r.languageFor('App.vue')?.id, 'vue-sfc');
    expect(r.languageFor('MAIN.PY')?.id, 'python');
    expect(r.languageFor('README'), isNull);
  });

  test('task variables are shell-quoted; shell variables pass through', () {
    expect(
      resolveTask('x', task('gcc \${fileRelative} -o \${fileStem}', 'file'), '/w', '/w/src/main.c').command,
      "gcc 'src/main.c' -o 'main'",
    );
    expect(
      resolveTask('x', task('python3 \${file}', 'file'), '/w', "/w/a'; rm -rf ~.py").command,
      r"python3 '/w/a'\''; rm -rf ~.py'",
    );
    expect(
      resolveTask('x', task('run -p \${PORT:-8080} \${workspace}'), '/w', null).command,
      "run -p \${PORT:-8080} '/w'",
    );
    expect(() => resolveTask('x', task('echo \${fiel}'), '/w', null), throwsArgumentError);
    expect(() => resolveTask('x', task('python3 \${file}', 'file'), '/w', null), throwsArgumentError);
    expect(() => resolveTask('x', task('echo \${workspace'), '/w', null), throwsArgumentError);
  });

  test('project detection: frameworks first, detect_contains, globs', () async {
    final r = bundled();
    final dir = await Directory.systemTemp.createTemp('mobcode');
    addTearDown(() => dir.delete(recursive: true));
    File(p.join(dir.path, 'package.json')).writeAsStringSync('{"dependencies":{"next":"15","react":"19"}}');
    File(p.join(dir.path, 'tsconfig.json')).writeAsStringSync('{}');
    final ids = (await r.detectProject(dir.path)).map((m) => m.id).toList();
    expect(ids.take(2).toSet(), {'nextjs', 'react'});
    expect(ids, containsAll(['javascript', 'typescript']));
    expect(ids, isNot(contains('vue')));

    final cs = await Directory.systemTemp.createTemp('mobcode');
    addTearDown(() => cs.delete(recursive: true));
    File(p.join(cs.path, 'Api.csproj')).writeAsStringSync('<Project/>');
    expect((await r.detectProject(cs.path)).map((m) => m.id), contains('csharp'));
  });

  test('invalid manifests are rejected', () {
    expect(() => PluginManifest.fromJson({'id': 'Bad Id', 'name': 'x', 'kind': 'deploy'}), throwsFormatException);
    expect(() => PluginManifest.fromJson({'id': 'x', 'name': 'x', 'kind': 'language'}), throwsFormatException);
  });

  test('Dart search fallback skips ignored dirs and binaries, is bounded', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode');
    addTearDown(() => dir.delete(recursive: true));
    Directory(p.join(dir.path, 'src')).createSync();
    Directory(p.join(dir.path, 'node_modules')).createSync();
    File(p.join(dir.path, 'src/main.rs')).writeAsStringSync('fn main() {\n    let Total = 1;\n}\n');
    File(p.join(dir.path, 'node_modules/x.js')).writeAsStringSync('total');
    File(p.join(dir.path, 'blob.bin')).writeAsBytesSync([...utf8.encode('total'), 0, 0]);
    final r = await searchProject(dir.path, 'total');
    expect(r.hits.map((h) => h.path), ['src/main.rs']);
    expect((r.hits.single.line, r.hits.single.col), (1, 8));

    File(p.join(dir.path, 'many.txt')).writeAsStringSync('x\n' * 1000);
    final bounded = await searchProject(dir.path, 'x', maxResults: 10);
    expect(bounded.hits.length, 10);
    expect(bounded.truncated, isTrue);
  });

  test('fuzzy score matches the Rust ranking', () {
    expect(fuzzyScore('mrs', 'src/main.rs'), isNotNull);
    expect(fuzzyScore('zzz', 'src/main.rs'), isNull);
    expect(fuzzyScore('main', 'src/main.rs')! > fuzzyScore('main', 'src/my_app/internal.rs')!, isTrue);
  });

  test('remote paths keep ~ expandable but stay quoted', () {
    expect(RemoteProcess.remotePathArg('~/my app'), "\"\$HOME\"/'my app'");
    expect(RemoteProcess.remotePathArg('~'), '"\$HOME"');
    expect(RemoteProcess.remotePathArg("/srv/a'b"), r"'/srv/a'\''b'");
  });
}
