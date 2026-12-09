import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/app_services.dart';
import 'package:mobcode/plugins/registry.dart';
import 'package:mobcode/settings/editor_settings.dart';
import 'package:mobcode/ui/editor_screen.dart';
import 'package:mobcode/ui/lsp_widgets.dart';
import 'package:mobcode/workspace/projects.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobcode/l10n.dart';

/// Mounts the real EditorScreen on a local project, with a deterministic fake
/// language server (test/fixtures/fake_lsp.py), and drives it like a user.
void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  // Real-time binding: the app starts a real language server process, whose
  // I/O never completes under the default fake-async test clock.
  final binding = LiveTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final hasPython = Process.runSync('sh', ['-c', 'command -v python3']).exitCode == 0;

  testWidgets('open file → LSP diagnostics in gutter + badge → typing shows completion → accept', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final reg = PluginRegistry()
      ..addAllFromJson(jsonDecode(File('assets/plugins_bundle.json').readAsStringSync()) as List);
    final script = p.absolute('test/fixtures/fake_lsp.py');
    reg.add(reg['c']!.withLsp(command: 'python3', args: [script]));

    final dir = await Directory.systemTemp.createTemp('mobcode-ui');
    addTearDown(() => dir.delete(recursive: true));
    File(p.join(dir.path, 'main.c')).writeAsStringSync('int main() {\n  BUG here;\n  \n}\n');
    AppServices.forTesting(reg, dir);
    // Explicit saves first; auto-save is checked at the end.
    AppServices.instance.settings.value = const EditorSettings(autoSave: false);
    final project = Project(id: 'p', name: 'demo', localPath: dir.path, lastOpened: DateTime.now());

    tester.view.physicalSize = const Size(1080, 2280);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: EditorScreen(project: project)));
    Future<void> settle([int ms = 300]) async {
      await Future<void>.delayed(Duration(milliseconds: ms));
      await tester.pump();
    }

    Future<void> until(bool Function() ok, String what) async {
      for (var i = 0; i < 60 && !ok(); i++) {
        await settle(100);
      }
      expect(ok(), isTrue, reason: 'timed out waiting for $what');
    }

    // Open main.c from the file drawer.
    await until(() => find.byTooltip('Explorateur').evaluate().isNotEmpty, 'workbench');
    expect(find.text('Ouvrir un fichier…'), findsOneWidget, reason: 'welcome actions');
    await tester.tap(find.byTooltip('Explorateur'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await settle();
    await until(() => find.text('main.c').evaluate().isNotEmpty, 'file tree');
    await tester.tap(find.text('main.c'));
    await settle();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await until(() => find.byType(CodeEditor).evaluate().isNotEmpty, 'editor to open main.c');
    // Status bar: language, cursor, location; breadcrumb shows the file.
    expect(find.text('C'), findsOneWidget, reason: 'language in the status bar');
    expect(find.text('Ln 1, Col 1'), findsOneWidget);
    expect(find.text('local'), findsOneWidget);
    expect(find.text('main.c'), findsWidgets, reason: 'tab + breadcrumb');

    // Fake server flags line 2 ("BUG"): error count in the status bar, gutter painted.
    await until(() => find.text(' 1  ').evaluate().isNotEmpty, 'error count in status bar');
    expect(find.byType(DiagnosticGutter), findsOneWidget);

    // Problems panel lists the diagnostic; tapping it jumps to the line.
    await tester.tap(find.text(' 1  '));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('fake error: BUG found'), findsOneWidget);
    expect(find.text('main.c [2, 1]'), findsOneWidget);
    await tester.tap(find.text('fake error: BUG found'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Type "pri" on the empty line 3 through the text input (as the IME does).
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    final controller = editor.controller!;
    controller.selection = const CodeLineSelection.collapsed(index: 2, offset: 2);
    await tester.tap(find.byType(CodeEditor));
    await tester.pump();
    controller.selection = const CodeLineSelection.collapsed(index: 2, offset: 2);
    await tester.pump();
    // re_editor uses the delta text-input model (like the Android IME):
    // insert each char as a delta against the state the editor last sent.
    // The IME keeps its own copy of the text between editor resyncs.
    String? imeText;
    int imeAt = 0;
    Future<void> typeChar(String ch) async {
      final log = tester.testTextInput.log;
      final client = log.lastWhere((c) => c.method == 'TextInput.setClient').arguments[0] as int;
      if (imeText == null) {
        final state = (log.lastWhere((c) => c.method == 'TextInput.setEditingState').arguments as Map)
            .cast<String, dynamic>();
        imeText = state['text'] as String;
        imeAt = state['selectionExtent'] as int;
      }
      final text = imeText!;
      final at = imeAt;
      imeText = text.substring(0, at) + ch + text.substring(at);
      imeAt = at + 1;
      final delta = {
        'oldText': text,
        'deltaText': ch,
        'deltaStart': at,
        'deltaEnd': at,
        'selectionBase': at + 1,
        'selectionExtent': at + 1,
        'selectionAffinity': 'TextAffinity.downstream',
        'selectionIsDirectional': false,
        'composingBase': -1,
        'composingExtent': -1,
      };
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.textInput.name,
        SystemChannels.textInput.codec.encodeMethodCall(
          MethodCall('TextInputClient.updateEditingStateWithDeltas', [
            client,
            {
              'deltas': [delta],
            },
          ]),
        ),
        (_) {},
      );
      await settle(150);
    }

    for (final ch in ['p', 'r', 'i']) {
      await typeChar(ch);
    }
    expect(controller.codeLines[2].text, '  pri', reason: 'typed through the IME');
    await until(() => find.text('printf').evaluate().isNotEmpty, 'completion popup');
    expect(find.text('println'), findsOneWidget);
    expect(find.text('private_helper'), findsOneWidget);

    // Accept "printf": the typed prefix is replaced, not duplicated.
    await tester.tap(find.text('printf'));
    await tester.pump();
    expect(controller.codeLines[2].text, '  printf');

    // Editing marks the tab dirty; Ctrl+S saves to disk atomically.
    expect(find.byTooltip('Non enregistré — fermer'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle();
    expect(File(p.join(dir.path, 'main.c')).readAsStringSync(), 'int main() {\n  BUG here;\n  printf\n}\n');
    expect(find.byTooltip('Non enregistré — fermer'), findsNothing);

    // Auto-save: a typing pause writes the file without any action.
    AppServices.instance.settings.value = const EditorSettings(autoSave: true);
    imeText = null; // the editor re-sent its state after the completion
    await typeChar('(');
    expect(find.byTooltip('Non enregistré — fermer'), findsOneWidget);
    await until(() => File(p.join(dir.path, 'main.c')).readAsStringSync().contains('printf('), 'auto-save');
    await settle();
    expect(find.byTooltip('Non enregistré — fermer'), findsNothing);

    // Leave cleanly (stops the language server).
    await tester.pumpWidget(const SizedBox());
    await settle(300);
  }, skip: !hasPython);
}
