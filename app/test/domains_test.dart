import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/app_services.dart';
import 'package:mobcode/plugins/activation.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/run/task_launcher.dart';
import 'package:mobcode/settings/global_env.dart';
import 'package:mobcode/ui/widgets/ide_widgets.dart';
import 'package:mobcode/ui/workbench/binary_view.dart';
import 'package:mobcode/ui/workbench/doc_preview.dart';
import 'package:mobcode/workspace/project_fs.dart';
import 'package:mobcode/workspace/projects.dart';
import 'package:path/path.dart' as p;
import 'package:mobcode/l10n.dart';

/// New domains: AI agents, reverse engineering, embedded, docs; on-demand
/// activation of tools and deploy targets; binary / image / doc viewers.
void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  final reg = PluginRegistry()..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
  AppServices.forTesting(reg, Directory.systemTemp);

  test('every domain used by a plugin has a chip in the store, and vice versa', () {
    final used = {for (final m in reg.all) ...m.categories};
    final chips = {for (final d in domains) d.id};
    expect(used.difference(chips), isEmpty, reason: 'domain without a chip');
    expect(chips.difference(used), isEmpty, reason: 'chip without plugins');
    for (final d in ['ai', 'security', 'embedded', 'docs', 'game', 'mobile']) {
      expect(reg.all.where((m) => m.categories.contains(d)).length, greaterThanOrEqualTo(5), reason: d);
    }
  });

  test('on-demand tools appear in Run only when activated; deploys also by marker', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-act');
    addTearDown(() => dir.delete(recursive: true));
    File(p.join(dir.path, 'main.c')).writeAsStringSync('int main(){}');
    File(p.join(dir.path, 'fly.toml')).writeAsStringSync('app = "x"');
    final launcher = TaskLauncher(
      Project(id: 'p', name: 'p', localPath: dir.path, lastOpened: DateTime.now()),
      LocalFs(dir.path),
    );
    Future<List<String>> ids() async => [for (final g in await launcher.available(p.join(dir.path, 'main.c'))) g.plugin.id];

    final before = await ids();
    expect(before, containsAll(['c', 'git', 'fly']), reason: 'language, default activation, deploy marker');
    expect(before, isNot(contains('radare2')));
    expect(before, isNot(contains('vercel')), reason: 'no vercel.json, not activated');

    await PluginActivation.instance.set('radare2', true);
    await PluginActivation.instance.set('claude-code', true);
    addTearDown(() async {
      await PluginActivation.instance.set('radare2', false);
      await PluginActivation.instance.set('claude-code', false);
    });
    expect(await ids(), containsAll(['radare2', 'claude-code']));
  });

  test('marker files activate agents (CLAUDE.md) through project detection', () async {
    final dir = await Directory.systemTemp.createTemp('mobcode-claude');
    addTearDown(() => dir.delete(recursive: true));
    File(p.join(dir.path, 'CLAUDE.md')).writeAsStringSync('# memo');
    expect((await reg.detectProject(dir.path)).map((m) => m.id), contains('claude-code'));
  });

  test('binary sniffing, magic numbers and hex lines', () {
    final elf = Uint8List.fromList([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0, ...List.filled(8, 0), 3, 0, 0xb7, 0]);
    expect(sniffFile('a.out', elf), FileKind.binary);
    expect(describeMagic(elf), 'ELF 64 bits · AArch64 · exécutable PIE / bibliothèque');
    expect(sniffFile('logo.PNG', Uint8List(4)), FileKind.image);
    expect(sniffFile('main.c', Uint8List.fromList(utf8.encode('int main(){}'))), FileKind.text);
    expect(describeMagic(Uint8List.fromList([0x50, 0x4b, 3, 4])), startsWith('Archive ZIP'));
    final line = hexLine(Uint8List.fromList(utf8.encode('Hello, MobCode!\x00x')), 0);
    expect(line, startsWith('00000000  48 65 6c 6c 6f 2c 20 4d  6f 62 43 6f 64 65 21 00'));
    expect(line, endsWith('Hello, MobCode!.'));
  });

  test('binary analysis offers reverse tools, APK tools only for APKs', () {
    final elf = binaryTasks('/p/a.out').map((e) => e.$1.id).toSet();
    expect(elf, containsAll(['binary-analysis', 'radare2']));
    expect(elf, isNot(contains('apk-reverse')));
    expect(binaryTasks('/p/app.apk').map((e) => e.$1.id), contains('apk-reverse'));
  });

  test('markdown preview renders GitHub flavour', () {
    final html = markdownToHtml('# Titre\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- [x] fait\n\n```dart\nvoid main() {}\n```\n');
    expect(html, contains('<h1'));
    expect(html, contains('<table>'));
    expect(html, contains('checkbox'));
    expect(html, contains('<code class="language-dart">'));
    expect(isMarkdownPath('README.md'), isTrue);
    expect(isHtmlPath('index.HTML'), isTrue);
  });

  test('global variables: parsed, quotes stripped, invalid keys ignored', () async {
    final f = File(p.join((await Directory.systemTemp.createTemp('mobcode-env')).path, 'global.env'));
    GlobalEnv.fileForTesting = f;
    await GlobalEnv.writeText('# clés\nANTHROPIC_API_KEY="sk-ant-123"\n1BAD=x\nURL=postgres://a@b:5432/db?x=1\n\n');
    expect(await GlobalEnv.load(), {'ANTHROPIC_API_KEY': 'sk-ant-123', 'URL': 'postgres://a@b:5432/db?x=1'});
  });
}
