import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/lsp/lsp_manager.dart';
import 'package:mobcode/plugins/plugin.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:mobcode/workspace/projects.dart';
import 'package:mobcode/l10n.dart';

/// A language server that is not installed is reported as such, so the
/// editor can offer a one-tap install instead of a cryptic error.
void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  test('missing server → status notInstalled', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode_nolsp');
    addTearDown(() => dir.delete(recursive: true));
    final project = Project(id: 'p', name: 'p', localPath: dir.path, lastOpened: DateTime.now());
    final mgr = LspManager(project, LocalFs(dir.path));
    const lang = PluginManifest(
      id: 'fake',
      name: 'Fake',
      kind: PluginKind.language,
      lsp: LspSpec(command: 'mobcode-no-such-language-server', install: 'echo install'),
    );
    final client = await mgr.clientFor(lang, '${dir.path}/a.fake');
    expect(client, isNull);
    final st = mgr.status.value['fake']!;
    expect(st.state, LspState.failed);
    expect(st.notInstalled, isTrue);
    expect(st.message, contains('introuvable'));
  });
}
