import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/plugins/plugin.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/run/task_launcher.dart';
import 'package:path/path.dart' as p;

/// Runs the generated command for real in sh.
Future<ProcessResult> sh(String cmd, String cwd) => Process.run('sh', ['-c', cmd], workingDirectory: cwd);

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('mobcode-prep'));
  tearDown(() => dir.delete(recursive: true));

  const step = PrepareSpec(label: 'install deps', check: 'test -f ready', run: 'touch ready && echo INSTALLED');

  test('runs the preparation only when its check fails, then the command', () async {
    final cmd = withPreparation('echo TASK', [step]);
    var r = await sh(cmd, dir.path);
    expect(r.exitCode, 0);
    expect(r.stdout, contains('▶ install deps'));
    expect(r.stdout, contains('INSTALLED'));
    expect(r.stdout, contains('TASK'));
    r = await sh(cmd, dir.path);
    expect(r.stdout, isNot(contains('INSTALLED')), reason: 'already prepared');
    expect(r.stdout, contains('TASK'));
  });

  test('a failing preparation stops before the command, with its exit code', () async {
    const broken = PrepareSpec(label: 'boom', check: 'false', run: 'exit 7');
    final r = await sh(withPreparation('echo TASK', [broken]), dir.path);
    expect(r.exitCode, 7);
    expect(r.stdout, isNot(contains('TASK')));
  });

  test('project-local tools are on PATH (node_modules/.bin, .venv)', () async {
    Directory(p.join(dir.path, 'node_modules/.bin')).createSync(recursive: true);
    final tool = File(p.join(dir.path, 'node_modules/.bin/mytool'))..writeAsStringSync('#!/bin/sh\necho FROM_NODE_BIN\n');
    await Process.run('chmod', ['+x', tool.path]);
    final r = await sh(withPreparation('mytool', const []), dir.path);
    expect(r.stdout, contains('FROM_NODE_BIN'));
  });

  test('catalog: node projects install deps, frameworks inherit from their languages', () {
    final reg = PluginRegistry()
      ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
    final express = prepareStepsFor(reg['express']!, reg);
    expect(express.map((s) => s.run), anyElement(contains('npm install')));
    expect(express.length, 1, reason: 'javascript + typescript share the same step: deduplicated');
    expect(prepareStepsFor(reg['django']!, reg).single.run, contains('.venv'));
    expect(prepareStepsFor(reg['cmake']!, reg).single.run, contains('compile_commands.json'));
  });

  test('node ready-check: missing or stale node_modules triggers install', () async {
    final reg = PluginRegistry()
      ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
    final check = reg['javascript']!.prepare.single.check;
    File(p.join(dir.path, 'package.json')).writeAsStringSync('{}');
    expect((await sh(check, dir.path)).exitCode, isNot(0), reason: 'no node_modules');
    Directory(p.join(dir.path, 'node_modules')).createSync();
    expect((await sh(check, dir.path)).exitCode, 0, reason: 'fresh node_modules');
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    File(p.join(dir.path, 'package.json')).writeAsStringSync('{"dependencies":{}}');
    expect((await sh(check, dir.path)).exitCode, isNot(0), reason: 'package.json changed');
    File(p.join(dir.path, 'package.json')).deleteSync();
    expect((await sh(check, dir.path)).exitCode, 0, reason: 'not a node project');
  });
}
