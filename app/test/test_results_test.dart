import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/test_results.dart';

bool onPath(String c) => Process.runSync('sh', ['-c', 'command -v $c']).exitCode == 0;

ProcessResult sh(String cmd, String dir) => Process.runSync('sh', ['-c', cmd], workingDirectory: dir);

void main() {
  test('pytest JUnit XML: pass, failure with message, skip', () {
    final dir = Directory.systemTemp.createTempSync('mobcode-pytest');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/test_calc.py').writeAsStringSync('''
import pytest

def test_ok():
    assert 1 + 1 == 2

def test_bad():
    assert 2 * 2 == 5, "math is broken"

@pytest.mark.skip(reason="later")
def test_skip():
    pass
''');
    sh('python3 -m pytest -q --junitxml=r.xml', dir.path);
    final r = parseJUnitXml(File('${dir.path}/r.xml').readAsStringSync());
    final byName = {for (final t in r) t.name: t};
    expect(byName['test_ok']!.status, TestStatus.passed);
    expect(byName['test_bad']!.status, TestStatus.failed);
    expect(byName['test_bad']!.message, contains('math is broken'));
    expect(byName['test_skip']!.status, TestStatus.skipped);
    expect(byName['test_ok']!.suite, 'test_calc');
  }, skip: onPath('python3') && sh('python3 -m pytest --version', '.').exitCode == 0 ? false : 'pytest missing');

  test('go test -json', () {
    final dir = Directory.systemTemp.createTempSync('mobcode-gotest');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/go.mod').writeAsStringSync('module demo\n\ngo 1.21\n');
    File('${dir.path}/calc_test.go').writeAsStringSync('''
package demo

import "testing"

func TestOk(t *testing.T) {}

func TestBad(t *testing.T) {
	t.Errorf("want %d got %d", 4, 5)
}
''');
    final r = parseGoTestJson(sh('go test -json ./...', dir.path).stdout as String);
    final bad = r.firstWhere((t) => t.name == 'TestBad');
    expect(r.firstWhere((t) => t.name == 'TestOk').status, TestStatus.passed);
    expect(bad.status, TestStatus.failed);
    expect(bad.message, contains('want 4 got 5'));
    expect((bad.file, bad.line), ('calc_test.go', 8));
  }, skip: onPath('go') ? false : 'go missing', timeout: const Timeout(Duration(minutes: 3)));

  test('cargo test output', () {
    const out = '''
running 3 tests
test tests::adds ... ok
test tests::fails ... FAILED
test tests::later ... ignored

failures:

---- tests::fails stdout ----

thread 'tests::fails' panicked at src/lib.rs:12:9:
assertion `left == right` failed
  left: 4
 right: 5

failures:
    tests::fails

test result: FAILED. 1 passed; 1 failed; 1 ignored; 0 measured; 0 filtered out
''';
    final r = parseCargoTest(out);
    expect(r.map((t) => (t.name, t.status)), [
      ('adds', TestStatus.passed),
      ('fails', TestStatus.failed),
      ('later', TestStatus.skipped),
    ]);
    expect(r[1].message, contains('left: 4'));
    expect((r[1].file, r[1].line), ('src/lib.rs', 12));
  });

  test('jest JSON', () {
    const json = '{"testResults":[{"name":"/p/sum.test.js","assertionResults":['
        '{"fullName":"sum adds","status":"passed","duration":3},'
        '{"fullName":"sum fails","status":"failed","duration":5,"failureMessages":["Expected: 3\\nReceived: 4"],"location":{"line":7}}]}]}';
    final r = parseJestJson(json);
    expect(r.length, 2);
    expect(r[1].status, TestStatus.failed);
    expect(r[1].message, contains('Received: 4'));
    expect(r[1].line, 7);
  });
}
