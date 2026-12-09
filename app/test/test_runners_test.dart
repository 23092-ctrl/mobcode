import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/test_results.dart';
import 'package:mobcode/run/test_runners.dart';
import 'package:mobcode/workspace/project_fs.dart';

bool onPath(String c) => Process.runSync('sh', ['-c', 'command -v $c']).exitCode == 0;

Future<List<TestCase>> runAll(Directory dir, String id, {TestCase? only}) async {
  final fs = LocalFs(dir.path);
  final r = (await detectTestRunners(fs)).firstWhere((x) => x.id == id);
  await fs.exec(only == null ? r.runAll : r.runOne(only));
  return r.parse(await fs.read('${dir.path}/${r.report}'));
}

void main() {
  test('pytest: detection, run, report with locations, single re-run', () async {
    final dir = Directory.systemTemp.createTempSync('mobcode-tr-py');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/test_math.py').writeAsStringSync('def test_add():\n    assert 1 + 1 == 2\n\n\ndef test_sub():\n    assert 3 - 1 == 1\n');
    final all = await runAll(dir, 'pytest');
    final sub = all.firstWhere((t) => t.name == 'test_sub');
    expect(sub.status, TestStatus.failed);
    expect((sub.file, sub.line), ('test_math.py', 5), reason: 'xunit1 gives file + line');
    final one = await runAll(dir, 'pytest', only: sub);
    expect(one.map((t) => t.name), ['test_sub'], reason: 'only the selected test ran');
    expect(File('${dir.path}/.mobcode/tests/.gitignore').existsSync(), isTrue);
  }, skip: Process.runSync('python3', ['-m', 'pytest', '--version']).exitCode == 0 ? false : 'pytest missing');

  test('cargo: run and parse', () async {
    final dir = Directory.systemTemp.createTempSync('mobcode-tr-rs');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/Cargo.toml').writeAsStringSync('[package]\nname = "demo"\nversion = "0.1.0"\nedition = "2021"\n');
    Directory('${dir.path}/src').createSync();
    File('${dir.path}/src/lib.rs').writeAsStringSync(
      'pub fn add(a: i32, b: i32) -> i32 { a + b }\n#[cfg(test)]\nmod tests {\n    use super::*;\n'
      '    #[test]\n    fn ok() { assert_eq!(add(1, 1), 2); }\n    #[test]\n    fn ko() { assert_eq!(add(2, 2), 5); }\n}\n',
    );
    final fs = LocalFs(dir.path);
    final r = (await detectTestRunners(fs)).firstWhere((x) => x.id == 'cargo');
    final res = await fs.exec(r.runAll);
    expect(res.ok, isFalse, reason: 'a failing test fails the run');
    final cases = r.parse(await fs.read('${dir.path}/${r.report}'));
    expect({for (final t in cases) t.name: t.status}, {'ok': TestStatus.passed, 'ko': TestStatus.failed});
    expect(cases.firstWhere((t) => t.name == 'ko').line, 8);
  }, skip: onPath('cargo') ? false : 'cargo missing', timeout: const Timeout(Duration(minutes: 4)));

  test('go: run and parse', () async {
    final dir = Directory.systemTemp.createTempSync('mobcode-tr-go');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/go.mod').writeAsStringSync('module demo\n\ngo 1.21\n');
    File('${dir.path}/a_test.go').writeAsStringSync('package demo\n\nimport "testing"\n\nfunc TestA(t *testing.T) {}\n\nfunc TestB(t *testing.T) { t.Fatal("boom") }\n');
    final cases = await runAll(dir, 'go');
    expect({for (final t in cases) t.name: t.status}, {'TestA': TestStatus.passed, 'TestB': TestStatus.failed});
  }, skip: onPath('go') ? false : 'go missing', timeout: const Timeout(Duration(minutes: 3)));
}
