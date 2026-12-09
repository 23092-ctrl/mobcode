import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/workspace/local_history.dart';

void main() {
  test('versions: newest first, duplicates skipped, capped', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-hist');
    addTearDown(() => dir.delete(recursive: true));
    final h = LocalHistory(dir);
    final t0 = DateTime(2026, 1, 1);
    await h.record('src/a.dart', 'v1', at: t0);
    await h.record('src/a.dart', 'v1', at: t0.add(const Duration(minutes: 1)));
    await h.record('src/a.dart', 'v2', at: t0.add(const Duration(minutes: 2)));
    await h.record('src/b.dart', 'other', at: t0);
    final v = await h.list('src/a.dart');
    expect([for (final e in v) await e.file.readAsString()], ['v2', 'v1'], reason: 'identical save not duplicated');
    for (var i = 0; i < LocalHistory.maxVersions + 5; i++) {
      await h.record('src/a.dart', 'n$i', at: t0.add(Duration(hours: i + 1)));
    }
    final capped = await h.list('src/a.dart');
    expect(capped.length, LocalHistory.maxVersions);
    expect(await capped.first.file.readAsString(), 'n${LocalHistory.maxVersions + 4}');
    expect((await h.list('src/b.dart')).length, 1, reason: 'files kept apart');
  });

  test('line diff', () {
    expect(lineDiff('a\nb\nc', 'a\nB\nc\nd'), [(' ', 'a'), ('-', 'b'), ('+', 'B'), (' ', 'c'), ('+', 'd')]);
    expect(lineDiff('x', 'x'), [(' ', 'x')]);
    final big = lineDiff(List.generate(3000, (i) => '$i').join('\n'), List.generate(3000, (i) => 'n$i').join('\n'), maxCells: 1000);
    expect(big.where((d) => d.$1 == '-').length, 3000, reason: 'bounded fallback');
  });
}
