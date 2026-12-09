import 'dart:convert';

enum TestStatus { passed, failed, skipped }

/// One test case from a runner's report.
class TestCase {
  final String suite; // file, module or class
  final String name;
  final TestStatus status;
  final double seconds;
  final String? message; // failure / error text
  final String? file; // source file when the report knows it
  final int? line; // 1-based
  const TestCase(this.suite, this.name, this.status, {this.seconds = 0, this.message, this.file, this.line});

  String get id => '$suite::$name';
}

String _unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#10;', '\n')
    .replaceAll('&#13;', '')
    .replaceAll('&amp;', '&');

String? _attr(String tag, String name) {
  final m = RegExp('\\b$name="([^"]*)"').firstMatch(tag);
  return m == null ? null : _unescape(m[1]!);
}

/// JUnit XML (pytest --junitxml, vitest/phpunit/maven/gradle reports).
List<TestCase> parseJUnitXml(String xml) {
  final out = <TestCase>[];
  final caseRe = RegExp(r'<testcase\b([^>]*?)(/>|>([\s\S]*?)</testcase>)');
  for (final m in caseRe.allMatches(xml)) {
    final attrs = m[1]!;
    final body = m[3] ?? '';
    final name = _attr(attrs, 'name') ?? '?';
    final suite = _attr(attrs, 'classname') ?? _attr(attrs, 'file') ?? '';
    final time = double.tryParse(_attr(attrs, 'time') ?? '') ?? 0;
    var status = TestStatus.passed;
    String? message;
    final fail = RegExp(r'<(failure|error)\b([^>]*?)(?:/>|>([\s\S]*?)</\1>)').firstMatch(body);
    if (fail != null) {
      status = TestStatus.failed;
      final msg = _attr(fail[2]!, 'message');
      final text = fail[3] == null ? null : _unescape(fail[3]!.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '')).trim();
      message = [?msg, if (text != null && text.isNotEmpty && text != msg) text].join('\n');
    } else if (RegExp(r'<skipped\b').hasMatch(body)) {
      status = TestStatus.skipped;
      message = _attr(RegExp(r'<skipped\b([^>]*)').firstMatch(body)![1]!, 'message');
    }
    out.add(
      TestCase(
        suite,
        name,
        status,
        seconds: time,
        message: message,
        file: _attr(attrs, 'file'),
        line: int.tryParse(_attr(attrs, 'line') ?? ''),
      ),
    );
  }
  return out;
}

/// `go test -json` event stream.
List<TestCase> parseGoTestJson(String out) {
  final results = <String, TestCase>{};
  final output = <String, StringBuffer>{};
  for (final l in out.split('\n')) {
    if (!l.startsWith('{')) continue;
    Map<String, dynamic> e;
    try {
      e = jsonDecode(l) as Map<String, dynamic>;
    } catch (_) {
      continue;
    }
    final test = e['Test'] as String?;
    if (test == null) continue;
    final pkg = '${e['Package'] ?? ''}';
    final key = '$pkg::$test';
    switch (e['Action']) {
      case 'output':
        output.putIfAbsent(key, StringBuffer.new).write(e['Output'] ?? '');
      case 'pass' || 'fail' || 'skip':
        final st = switch (e['Action']) {
          'pass' => TestStatus.passed,
          'fail' => TestStatus.failed,
          _ => TestStatus.skipped,
        };
        final text = output[key]?.toString() ?? '';
        final loc = RegExp(r'(\w+_test\.go):(\d+):').firstMatch(text);
        results[key] = TestCase(
          pkg,
          test,
          st,
          seconds: (e['Elapsed'] as num?)?.toDouble() ?? 0,
          message: st == TestStatus.failed ? text.trim() : null,
          file: loc?[1],
          line: loc == null ? null : int.parse(loc[2]!),
        );
    }
  }
  return results.values.toList();
}

/// `cargo test` human output ("test path::name ... ok|FAILED|ignored").
List<TestCase> parseCargoTest(String out) {
  final res = <TestCase>[];
  final failures = <String, String>{};
  final block = RegExp(r'---- (\S+) stdout ----\n([\s\S]*?)(?=\n---- |\n\nfailures:|\ntest result:)');
  for (final m in block.allMatches(out)) {
    failures[m[1]!] = m[2]!.trim();
  }
  for (final m in RegExp(r'^test (\S+) \.\.\. (ok|FAILED|ignored)', multiLine: true).allMatches(out)) {
    final full = m[1]!;
    final i = full.lastIndexOf('::');
    final st = switch (m[2]) {
      'ok' => TestStatus.passed,
      'FAILED' => TestStatus.failed,
      _ => TestStatus.skipped,
    };
    final msg = failures[full];
    final loc = msg == null ? null : RegExp(r'(src/[\w/]+\.rs|tests/[\w/]+\.rs):(\d+):').firstMatch(msg);
    res.add(
      TestCase(
        i < 0 ? '' : full.substring(0, i),
        i < 0 ? full : full.substring(i + 2),
        st,
        message: msg,
        file: loc?[1],
        line: loc == null ? null : int.parse(loc[2]!),
      ),
    );
  }
  return res;
}

/// Jest `--json` report.
List<TestCase> parseJestJson(String json) {
  final out = <TestCase>[];
  final Map<String, dynamic> r;
  try {
    r = jsonDecode(json) as Map<String, dynamic>;
  } catch (_) {
    return out;
  }
  for (final f in ((r['testResults'] as List?) ?? const []).whereType<Map<String, dynamic>>()) {
    final file = f['name'] as String? ?? '';
    for (final a in ((f['assertionResults'] as List?) ?? const []).whereType<Map<String, dynamic>>()) {
      final st = switch (a['status']) {
        'passed' => TestStatus.passed,
        'failed' => TestStatus.failed,
        _ => TestStatus.skipped,
      };
      final loc = a['location'] as Map?;
      out.add(
        TestCase(
          file,
          '${a['fullName'] ?? a['title']}',
          st,
          seconds: ((a['duration'] as num?) ?? 0) / 1000,
          message: ((a['failureMessages'] as List?) ?? const []).join('\n').trim().isEmpty
              ? null
              : ((a['failureMessages'] as List).join('\n')).trim(),
          file: file,
          line: (loc?['line'] as num?)?.toInt(),
        ),
      );
    }
  }
  return out;
}
