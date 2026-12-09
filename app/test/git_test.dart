import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/workbench/side_panel.dart';
import 'package:mobcode/workspace/project_fs.dart';

void main() {
  final hasGit = Process.runSync('sh', ['-c', 'command -v git']).exitCode == 0;

  test('status parsing: branch, modified, untracked, renamed, deleted', () {
    final s = parseGitStatus('## main...origin/main [ahead 1]\n M src/a.c\n?? new file.txt\nR  old.c -> new.c\n D gone.c\n');
    expect(s.branch, 'main');
    expect(s.changes.map((c) => (c.letter, c.path)).toList(), [
      ('M', 'src/a.c'),
      ('U', 'new file.txt'),
      ('R', 'new.c'),
      ('D', 'gone.c'),
    ]);
    expect(parseGitStatus('## No commits yet on master\n').branch, 'master');
  });

  test('diff commands used by the diff screen, on a real repository', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-git');
    addTearDown(() => dir.delete(recursive: true));
    final fs = LocalFs(dir.path);
    for (final c in [
      'git init -q && git config user.email t@t && git config user.name t',
      "printf 'a\\nb\\nc\\n' > f.txt && git add . && git commit -qm init",
      "printf 'a\\nB\\nc\\nd\\n' > f.txt && printf 'hello\\n' > 'new file.txt'",
    ]) {
      expect((await fs.exec(c)).ok, isTrue, reason: c);
    }
    final st = parseGitStatus((await fs.exec('git status --porcelain=v1 -b')).out);
    expect(st.changes.map((c) => c.letter), containsAll(['M', 'U']));

    final tracked = await fs.exec("git diff --no-color HEAD -- 'f.txt'");
    expect(tracked.out, contains('-b'));
    expect(tracked.out, contains('+B'));
    expect(tracked.out, contains('+d'));
    final untracked = await fs.exec("git diff --no-color --no-index -- /dev/null 'new file.txt'; true");
    expect(untracked.out, contains('+hello'));
  }, skip: hasGit ? false : 'git absent');
}
