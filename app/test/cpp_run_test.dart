import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/workspace/templates.dart';
import 'package:path/path.dart' as p;

/// The C++ "Run" follows the project's build system (regression: running
/// main.cpp of the CMake template failed with "greeter.hpp: No such file").
void main() {
  final reg = PluginRegistry()
    ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
  final run = reg['cpp']!.tasks.firstWhere((t) => t.id == 'run');
  final hasTools = Process.runSync('sh', ['-c', 'command -v c++ && command -v cmake && command -v ninja']).exitCode == 0;

  Future<ProcessResult> runIn(String ws, String file) {
    final cmd = resolveTask('cpp', run, ws, p.join(ws, file)).command;
    return Process.run('sh', ['-c', cmd], workingDirectory: ws);
  }

  Future<Directory> tmp() async {
    final d = await Directory.systemTemp.createTemp('mobcode-cpp');
    addTearDown(() => d.delete(recursive: true));
    return d;
  }

  test('CMake template: Run on src/main.cpp builds the whole project and runs it', () async {
    final d = await tmp();
    final ws = p.join(d.path, 'fnkk'); // executable named after the project
    for (final MapEntry(key: rel, value: content)
        in projectTemplates.firstWhere((t) => t.id == 'cmake-cpp').render('fnkk').entries) {
      File(p.join(ws, rel))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }
    final r = await runIn(ws, 'src/main.cpp');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('Bonjour, fnkk !'));
    expect(File(p.join(ws, 'compile_commands.json')).existsSync(), isTrue);
    final again = await runIn(ws, 'src/main.cpp');
    expect(again.stdout, isNot(contains('Configuring')), reason: 'no reconfigure on second run');
  }, skip: hasTools ? false : 'c++/cmake/ninja absent');

  test('no build system: compiles the folder sources with include/', () async {
    final d = await tmp();
    File(p.join(d.path, 'include/math.hpp'))
      ..createSync(recursive: true)
      ..writeAsStringSync('int twice(int);\n');
    File(p.join(d.path, 'math.cpp')).writeAsStringSync('#include "math.hpp"\nint twice(int x){return 2*x;}\n');
    File(p.join(d.path, 'app.cpp')).writeAsStringSync(
      '#include <iostream>\n#include "math.hpp"\nint main(){std::cout<<"r="<<twice(21)<<"\\n";}\n',
    );
    final r = await runIn(d.path, 'app.cpp');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('r=42'));
  }, skip: hasTools ? false : 'c++ absent');

  test('several programs in one folder: only the current file is built', () async {
    final d = await tmp();
    File(p.join(d.path, 'a.cpp')).writeAsStringSync('#include <cstdio>\nint main(){puts("A");}\n');
    File(p.join(d.path, 'b.cpp')).writeAsStringSync('#include <cstdio>\nint main(){puts("B");}\n');
    final r = await runIn(d.path, 'b.cpp');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout.trim(), 'B');
  }, skip: hasTools ? false : 'c++ absent');
}
