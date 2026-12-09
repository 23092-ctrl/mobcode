import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/core/native_core.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:path/path.dart' as p;

/// Executes the generated remote search command with the local `sh`, so the
/// shell quoting and the backend chain (rg / GNU grep / POSIX) run for real.
/// The BusyBox branch is covered by test/lsp_remote_e2e_test.dart (Alpine).
void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp("mobcode it's");
    Directory(p.join(dir.path, 'src')).createSync();
    Directory(p.join(dir.path, 'node_modules/x')).createSync(recursive: true);
    File(p.join(dir.path, 'src/a file.c')).writeAsStringSync("int main() {\n  return Total; // it's\n}\n");
    File(p.join(dir.path, 'node_modules/x/i.js')).writeAsStringSync('total');
  });
  tearDown(() => dir.delete(recursive: true));

  Future<SearchResults> run(String q, {bool regex = false, bool cs = false, int max = 500}) async {
    final cmd = SftpFs.searchCommand(dir.path, q, regex: regex, caseSensitive: cs, max: max);
    final out = (await Process.run('sh', ['-c', cmd])).stdout as String;
    return SftpFs.parseSearchOutput(out, q, regex: regex, caseSensitive: cs, max: max);
  }

  test('finds matches with spaces/quotes in paths and queries, skips node_modules', () async {
    final r = await run('total');
    expect(r.hits.map((h) => h.path), ['src/a file.c']);
    expect((r.hits.single.line, r.hits.single.col), (1, 9));
    expect((await run("it's")).hits, hasLength(1));
  });

  test('case sensitivity and regex', () async {
    expect((await run('total', cs: true)).hits, isEmpty);
    expect((await run(r'ret\w+ T', regex: true)).hits.single.col, 2);
  });

  test('bounded output is flagged as truncated', () async {
    File(p.join(dir.path, 'many.txt')).writeAsStringSync('total\n' * 50);
    final r = await run('total', max: 10);
    expect(r.hits, hasLength(10));
    expect(r.truncated, isTrue);
  });

  test('file listing prunes heavy dirs', () async {
    final out = (await Process.run('sh', ['-c', SftpFs.listFilesCommand(dir.path)])).stdout as String;
    expect(out.trim().split('\n'), ['./src/a file.c']);
  });
}
