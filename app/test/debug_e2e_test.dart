@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/debug/debug_adapters.dart';
import 'package:mobcode/debug/debug_session.dart';
import 'package:mobcode/workspace/project_fs.dart';

bool onPath(String c) => Process.runSync('sh', ['-c', 'command -v $c']).exitCode == 0;
bool hasDebugpy() => Process.runSync('python3', ['-c', 'import debugpy']).exitCode == 0;

Future<void> until(DebugSession s, bool Function() ok, String what) async {
  final done = Completer<void>();
  void check() {
    if (ok() && !done.isCompleted) done.complete();
  }

  s.addListener(check);
  check();
  try {
    await done.future.timeout(const Duration(seconds: 30), onTimeout: () => throw TimeoutException(what));
  } finally {
    s.removeListener(check);
  }
}

Future<DebugSession> launch(String dir, DebugTarget t, String program, String file, int line) async {
  final fs = LocalFs(dir);
  final (peer, _, kill) = await startAdapter(fs, t.adapter);
  final s = DebugSession(peer, name: t.label, kill: kill);
  s.breakpoints[file] = {line};
  await s.start(t.launch(program, dir), adapterId: t.adapterId);
  return s;
}

void main() {
  test('C: build with -g, stop on a breakpoint, read variables, step, see output', () async {
    final dir = (await Directory.systemTemp.createTemp('mobcode-dbg')).path;
    final file = '$dir/calc.c';
    File(file).writeAsStringSync('#include <stdio.h>\nint main(void) {\n  int a = 20;\n  int b = a + 22;\n  printf("b=%d\\n", b);\n  return 0;\n}\n');
    final t = debugTargetFor('c', file)!;
    final build = await LocalFs(dir).exec(t.build!);
    final program = programFromBuildOutput(build.out);
    expect(program, isNotNull, reason: build.out);

    final s = await launch(dir, t, program!, file, 4);
    await until(s, () => s.state == DebugState.stopped && s.scopes.isNotEmpty, 'stop at line 4');
    expect(s.topFrame!.line, 4);
    expect(s.topFrame!.name, 'main');
    final locals = await s.loadVariables(s.scopes.first.$2);
    expect(locals.firstWhere((v) => v.name == 'a').value, '20');

    await s.stepOver();
    await until(s, () => s.state == DebugState.stopped && s.topFrame?.line == 5 && s.scopes.isNotEmpty, 'step to line 5');
    final after = await s.loadVariables(s.scopes.first.$2);
    expect(after.firstWhere((v) => v.name == 'b').value, '42');

    await s.evaluate('a * 2');
    expect(s.console.last.text, '40');

    await s.continue_();
    await until(s, () => s.state == DebugState.terminated, 'program end');
    expect(s.console.map((l) => l.text).join(), contains('b=42'));
  }, skip: onPath('gdb') && onPath('cc') ? false : 'gdb missing', timeout: const Timeout(Duration(minutes: 2)));

  test('Python: debugpy breakpoint and variables', () async {
    final dir = (await Directory.systemTemp.createTemp('mobcode-dbgpy')).path;
    final file = '$dir/app.py';
    File(file).writeAsStringSync('def total(xs):\n    s = sum(xs)\n    return s\n\nprint("r", total([1, 2, 3]))\n');
    final t = debugTargetFor('python', file)!;
    final s = await launch(dir, t, file, file, 3);
    await until(s, () => s.state == DebugState.stopped && s.scopes.isNotEmpty, 'stop at line 3');
    expect(s.topFrame!.name, 'total');
    final locals = await s.loadVariables(s.scopes.first.$2);
    expect(locals.firstWhere((v) => v.name == 's').value, '6');
    await s.continue_();
    await until(s, () => s.state == DebugState.terminated, 'end');
    expect(s.console.map((l) => l.text).join(), contains('r 6'));
  }, skip: hasDebugpy() ? false : 'debugpy missing', timeout: const Timeout(Duration(minutes: 2)));

  test('Node.js: js-debug child session, breakpoint, variables, output', () async {
    final dir = (await Directory.systemTemp.createTemp('mobcode-dbgjs')).path;
    final file = '$dir/app.js';
    File(file).writeAsStringSync('function add(a, b) {\n  const s = a + b;\n  return s;\n}\nconsole.log("r", add(2, 40));\n');
    final t = debugTargetFor('javascript', file)!;
    final fs = LocalFs(dir);
    final setup = await fs.exec(t.setup);
    expect(setup.ok, isTrue, reason: setup.out);
    final (peer, connect, kill) = await startTcpAdapter(fs, t.adapter, t.tcpPort!);
    final s = DebugSession(peer, name: t.label, kill: kill, connectChild: connect);
    s.breakpoints[file] = {3};
    await s.start(t.launch(file, dir), adapterId: t.adapterId);
    await until(s, () => s.state == DebugState.stopped && s.scopes.isNotEmpty, 'stop at line 3');
    expect(s.topFrame!.line, 3);
    final locals = await s.loadVariables(s.scopes.first.$2);
    expect(locals.firstWhere((v) => v.name == 's').value, '42');
    await s.evaluate('a * 10');
    expect(s.console.last.text, '20');
    await s.continue_();
    await until(s, () => s.state == DebugState.terminated, 'end');
    expect(s.console.map((l) => l.text).join(), contains('r 42'));
  }, skip: onPath('node') && onPath('curl') ? false : 'node missing', timeout: const Timeout(Duration(minutes: 3)));
}
