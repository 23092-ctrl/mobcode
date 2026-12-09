import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/workbench/git_tools.dart';
import 'package:mobcode/ui/workbench/side_panel.dart';
import 'package:mobcode/workspace/project_fs.dart';

void main() {
  test('staging, history and branches on a real repository', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-git');
    addTearDown(() => dir.delete(recursive: true));
    final fs = LocalFs(dir.path);
    Future<String> git(String c) async {
      final r = await fs.exec(c);
      expect(r.ok, isTrue, reason: '$c → ${r.out}');
      return r.out;
    }

    await git('git init -q -b main && git config user.email t@t && git config user.name Ada');
    File('${dir.path}/a.txt').writeAsStringSync('1\n');
    await git('git add -A && git commit -qm "premier | commit"');
    File('${dir.path}/a.txt').writeAsStringSync('2\n');
    File('${dir.path}/b.txt').writeAsStringSync('new\n');
    await git('git add a.txt');

    final st = parseGitStatus(await git('git status --porcelain=v1 -b'));
    final a = st.changes.firstWhere((c) => c.path == 'a.txt');
    final b = st.changes.firstWhere((c) => c.path == 'b.txt');
    expect((a.staged, a.unstaged), (true, false));
    expect((b.staged, b.unstaged, b.letter), (false, true, 'U'));

    await git('git commit -qm second');
    final log = parseGitLog(await git(gitLogCommand()));
    expect(log.map((c) => c.subject), ['second', 'premier | commit'], reason: 'subjects with | survive');
    expect(log.first.author, 'Ada');
    expect(log.first.refs, contains('main'));

    await git('git switch -q -c feature/x');
    final br = parseBranches(await git('git branch --no-color'));
    expect(br.first, ('feature/x', true), reason: 'current first');
    expect(br.map((e) => e.$1), containsAll(['main', 'feature/x']));
  }, skip: Process.runSync('sh', ['-c', 'command -v git']).exitCode == 0 ? false : 'git missing');
}
