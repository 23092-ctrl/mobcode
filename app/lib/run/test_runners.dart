import '../plugins/registry.dart' show shellQuote;
import '../workspace/project_fs.dart';
import 'test_results.dart';

/// A project's test framework: how to run everything / one test, and where
/// the machine-readable report lands.
class TestRunner {
  final String id, label;
  final String runAll;
  final String Function(TestCase t) runOne;

  /// Report file, relative to the project root.
  final String report;
  final List<TestCase> Function(String report) parse;
  const TestRunner({
    required this.id,
    required this.label,
    required this.runAll,
    required this.runOne,
    required this.report,
    required this.parse,
  });
}

const reportDir = '.mobcode/tests';
const _mk = "mkdir -p $reportDir && printf '*\\n' > $reportDir/.gitignore; ";
String _q(String s) => shellQuote(s);

/// Runners found in the project root (several in a monorepo).
Future<List<TestRunner>> detectTestRunners(ProjectFs fs) async {
  final names = {for (final e in await fs.list(fs.root)) e.name};
  Future<String> read(String n) async {
    try {
      return await fs.read(fs.ctx.join(fs.root, n));
    } catch (_) {
      return '';
    }
  }

  final out = <TestRunner>[];
  final pkg = names.contains('package.json') ? await read('package.json') : '';
  final pyproject = names.contains('pyproject.toml') ? await read('pyproject.toml') : '';

  final py = names.contains('pytest.ini') ||
      names.contains('conftest.py') ||
      names.contains('tests') ||
      pyproject.contains('pytest') ||
      names.any((n) => n.startsWith('test_') && n.endsWith('.py'));
  if (py) {
    const r = '$reportDir/pytest.xml';
    const base = 'PY=python3; [ -x .venv/bin/python ] && PY=.venv/bin/python; "\$PY" -m pytest -o junit_family=xunit1 --junitxml=$r';
    out.add(
      TestRunner(
        id: 'pytest',
        label: 'pytest',
        runAll: '$_mk$base',
        runOne: (t) => '$_mk$base -k ${_q(t.name.replaceAll(RegExp(r'\[.*\]$'), ''))}',
        report: r,
        // pytest reports 0-based lines; the editor works with 1-based ones.
        parse: (x) => [
          for (final t in parseJUnitXml(x))
            TestCase(t.suite, t.name, t.status, seconds: t.seconds, message: t.message, file: t.file, line: t.line == null ? null : t.line! + 1),
        ],
      ),
    );
  }
  if (pkg.contains('"vitest"')) {
    const r = '$reportDir/vitest.xml';
    out.add(
      TestRunner(
        id: 'vitest',
        label: 'Vitest',
        runAll: '${_mk}npx vitest run --reporter=default --reporter=junit --outputFile.junit=$r',
        runOne: (t) => '${_mk}npx vitest run --reporter=default --reporter=junit --outputFile.junit=$r -t ${_q(t.name)}',
        report: r,
        parse: parseJUnitXml,
      ),
    );
  } else if (pkg.contains('"jest"')) {
    const r = '$reportDir/jest.json';
    out.add(
      TestRunner(
        id: 'jest',
        label: 'Jest',
        runAll: '${_mk}npx jest --json --outputFile=$r',
        runOne: (t) => '${_mk}npx jest --json --outputFile=$r -t ${_q(t.name)}',
        report: r,
        parse: parseJestJson,
      ),
    );
  }
  if (names.contains('go.mod')) {
    const r = '$reportDir/go.json';
    out.add(
      TestRunner(
        id: 'go',
        label: 'go test',
        // JSON for the panel, readable lines for the terminal.
        runAll: '${_mk}go test -json ./... > $r; s=\$?; grep -o \'"Output":"[^"]*\' $r | sed \'s/"Output":"//; s/\\\\n\$//; s/\\\\t/\t/g\'; exit \$s',
        runOne: (t) => '${_mk}go test -json -run ${_q('^${t.name}\$')} ${t.suite.isEmpty ? './...' : _q(t.suite)} > $r; s=\$?; '
            'grep -o \'"Output":"[^"]*\' $r | sed \'s/"Output":"//; s/\\\\n\$//\'; exit \$s',
        report: r,
        parse: parseGoTestJson,
      ),
    );
  }
  if (names.contains('Cargo.toml')) {
    const r = '$reportDir/cargo.txt';
    out.add(
      TestRunner(
        id: 'cargo',
        label: 'cargo test',
        // sh has no PIPESTATUS: success = no failing "test result" line.
        runAll: '${_mk}cargo test 2>&1 | tee $r; ! grep -q "^test result: FAILED\\|^error" $r',
        runOne: (t) =>
            '${_mk}cargo test ${_q(t.suite.isEmpty ? t.name : '${t.suite}::${t.name}')} -- --exact 2>&1 | tee $r; '
            '! grep -q "^test result: FAILED\\|^error" $r',
        report: r,
        parse: parseCargoTest,
      ),
    );
  }
  if (names.contains('phpunit.xml') || names.contains('phpunit.xml.dist')) {
    const r = '$reportDir/phpunit.xml';
    out.add(
      TestRunner(
        id: 'phpunit',
        label: 'PHPUnit',
        runAll: '${_mk}vendor/bin/phpunit --colors=always --log-junit $r',
        runOne: (t) => '${_mk}vendor/bin/phpunit --colors=always --log-junit $r --filter ${_q(t.name)}',
        report: r,
        parse: parseJUnitXml,
      ),
    );
  }
  if (names.contains('pom.xml')) {
    const r = '$reportDir/maven.xml';
    const collect = 'cat target/surefire-reports/*.xml > $r 2>/dev/null';
    out.add(
      TestRunner(
        id: 'maven',
        label: 'Maven',
        runAll: '${_mk}mvn -q test; s=\$?; $collect; exit \$s',
        runOne: (t) => '${_mk}mvn -q test -Dtest=${_q('${t.suite.split('.').last}#${t.name}')}; s=\$?; $collect; exit \$s',
        report: r,
        parse: parseJUnitXml,
      ),
    );
  }
  if (names.contains('build.gradle') || names.contains('build.gradle.kts')) {
    const r = '$reportDir/gradle.xml';
    const collect = 'cat build/test-results/test/*.xml */build/test-results/test/*.xml > $r 2>/dev/null';
    out.add(
      TestRunner(
        id: 'gradle',
        label: 'Gradle',
        runAll: '$_mk./gradlew test; s=\$?; $collect; exit \$s',
        runOne: (t) => '$_mk./gradlew test --tests ${_q('${t.suite}.${t.name}')}; s=\$?; $collect; exit \$s',
        report: r,
        parse: parseJUnitXml,
      ),
    );
  }
  return out;
}
