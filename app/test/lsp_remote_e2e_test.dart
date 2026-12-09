@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/lsp/lsp_manager.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/run/runner.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:mobcode/workspace/projects.dart';

/// Remote workspace end-to-end: SFTP file ops + a language server started on
/// the SSH host, through the classes the editor uses. Needs a throwaway host:
///
///   docker run -d --name mobcode-ssh-test -p 127.0.0.1:2299:2222 \
///     -e PASSWORD_ACCESS=true -e USER_NAME=dev -e USER_PASSWORD=mobcode-test \
///     lscr.io/linuxserver/openssh-server
///   docker exec mobcode-ssh-test apk add clang-extra-tools musl-dev clang
///   MOBCODE_SSH_TEST=dev:mobcode-test@127.0.0.1:2299 flutter test test/lsp_remote_e2e_test.dart
void main() {
  final spec = Platform.environment['MOBCODE_SSH_TEST'];
  final skip = spec == null ? 'MOBCODE_SSH_TEST not set' : false;

  late SSHClient client;
  late SftpFs fs;
  late String dir;

  setUpAll(() async {
    if (spec == null) return;
    final m = RegExp(r'^(.+?):(.+)@(.+):(\d+)$').firstMatch(spec)!;
    client = SSHClient(
      await SSHSocket.connect(m[3]!, int.parse(m[4]!)),
      username: m[1]!,
      onPasswordRequest: () => m[2]!,
    );
    await client.authenticated;
    dir = 'mobcode-e2e-${DateTime.now().microsecondsSinceEpoch}';
    await client.run('mkdir -p $dir/src');
    fs = await SftpFs.open(client, dir);
  });

  tearDownAll(() async {
    if (spec == null) return;
    await client.run('rm -rf $dir');
    await fs.close();
  });

  test('SFTP: write (atomic, overwrite), read, list, search, quick-open', () async {
    final path = fs.ctx.join(fs.root, 'src', 'main.c');
    await fs.write(path, 'int main(void) { return 0; }\n');
    await fs.write(path, 'int main(void) { return 42; } // héllo\n'); // overwrite existing
    expect(await fs.read(path), 'int main(void) { return 42; } // héllo\n');
    expect((await fs.list(fs.ctx.join(fs.root, 'src'))).map((e) => e.name), [
      'main.c',
    ], reason: 'no leftover .mobcode-tmp');
    final hits = await fs.search('RETURN 42');
    expect(hits.hits.single.path, 'src/main.c');
    expect(hits.hits.single.line, 0);
    expect(await fs.quickOpen('mainc'), ['src/main.c']);
  }, skip: skip);

  test(
    'LSP over SSH: clangd on the host — diagnostics, completion, definition',
    () async {
      const src =
          '#include <stdio.h>\n'
          'int twice(int v) { return 2 * v; }\n'
          'int main(void) {\n'
          '  int r = twice(3);\n'
          '  nope = 1;\n'
          '  pri\n'
          '  return r;\n'
          '}\n';
      final path = fs.ctx.join(fs.root, 'src', 'lsp.c');
      await fs.write(path, src);
      final project = Project(id: 'r', name: 'r', sshProfileId: 'x', remotePath: dir, lastOpened: DateTime.now());
      final mgr = LspManager(project, fs);
      addTearDown(mgr.dispose);
      final reg = PluginRegistry()
        ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
      final c = await mgr.clientFor(reg['c']!, path);
      expect(c, isNotNull, reason: mgr.status.value['c']?.message);
      final uri = fileUri(fs, path);
      expect(uri, startsWith('file:///'), reason: 'absolute host path');
      c!.didOpen(uri, src);

      final done = Completer<List<Diagnostic>>();
      void check() {
        final d = c.diagnostics.value[uri];
        if (d != null && d.any((x) => x.message.contains('nope')) && !done.isCompleted) done.complete(d);
      }

      c.diagnostics.addListener(check);
      final diags = await done.future.timeout(const Duration(seconds: 60));
      expect(diags.firstWhere((x) => x.message.contains('nope')).range.start.line, 4);

      final items = await c.completion(uri, const LspPosition(5, 5));
      expect(items.map((i) => i.label.trim()), anyElement(startsWith('printf')));

      final defs = await c.definition(uri, const LspPosition(3, 11));
      expect(pathFromUri(fs, defs.first.uri), path);
      expect(defs.first.range.start.line, 1);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'missing server on the host reports exit 127 with the install hint',
    () async {
      final project = Project(id: 'r', name: 'r', sshProfileId: 'x', remotePath: dir, lastOpened: DateTime.now());
      final mgr = LspManager(project, fs);
      final reg = PluginRegistry()
        ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
      final c = await mgr.clientFor(
        reg['python']!.withLsp(command: 'no-such-lsp-xyz', install: 'pip install pyright'),
        fs.ctx.join(fs.root, 'a.py'),
      );
      expect(c, isNull);
      final st = mgr.status.value['python']!;
      expect(st.state, LspState.failed);
      expect(st.message, allOf(contains('introuvable sur l\'hôte'), contains('pip install pyright')));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'remote task: runs in the project dir (with ~), streams output, reports exit code',
    () async {
      final m = RegExp(r'^(.+?):(.+)@(.+):(\d+)$').firstMatch(spec!)!;
      final c2 = SSHClient(
        await SSHSocket.connect(m[3]!, int.parse(m[4]!)),
        username: m[1]!,
        onPasswordRequest: () => m[2]!,
      );
      final proc = await RemoteProcess.startWithClient(
        c2,
        'test',
        remotePath: '~/$dir',
        command: 'pwd; ls src; exit 3',
      );
      final out = StringBuffer();
      final sub = proc.output.listen((b) => out.write(utf8.decode(b, allowMalformed: true)));
      expect(await proc.exitCode.timeout(const Duration(seconds: 20)), 3);
      await sub.cancel();
      expect(out.toString(), contains('/$dir'));
      expect(out.toString(), contains('main.c'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
