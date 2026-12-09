import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/local_completion.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/lsp/snippets.dart';
import 'package:mobcode/ui/lsp_widgets.dart';
import 'package:mobcode/ui/workbench/chrome.dart';
import 'package:re_editor/re_editor.dart';

/// Completion with no language server installed, for every language, and
/// always-reachable undo / redo.
void main() {
  final bundle = jsonDecode(File('assets/plugins_bundle.json').readAsStringSync());
  final plugins = (bundle is Map ? bundle['plugins'] : bundle) as List;
  final languages = [
    for (final p in plugins)
      if (p['kind'] == 'language') (id: p['id'] as String, hl: p['highlight'] as String?),
  ];

  test('snippet expansion mirrors placeholders and selects the first one', () {
    final item = CompletionItem(
      label: 'for',
      kind: 15,
      insertText: r'for (int ${1:i} = 0; $1 < ${2:n}; $1++) {\n\t$0\n}'.replaceAll(r'\n', '\n').replaceAll(r'\t', '\t'),
      isSnippet: true,
      filterText: 'for',
      sortText: 'for',
    );
    final (text, start, end) = item.expandSelection();
    expect(text, 'for (int i = 0; i < n; i++) {\n\t\n}');
    expect(text.substring(start, end), 'i', reason: 'typing replaces the first placeholder');
  });

  test('every built-in snippet expands to clean text', () {
    var count = 0;
    for (final l in languages) {
      for (final s in snippetsFor(l.id)) {
        count++;
        final item = CompletionItem(
          label: s.prefix,
          kind: 15,
          insertText: s.body,
          isSnippet: true,
          filterText: s.prefix,
          sortText: s.prefix,
        );
        final (text, start, end) = item.expandSelection();
        expect(RegExp(r'\$\{?\d').hasMatch(text), isFalse, reason: '${l.id}/${s.prefix}: $text');
        expect(start, inInclusiveRange(0, text.length));
        expect(end, inInclusiveRange(start, text.length));
      }
    }
    expect(count, greaterThan(150));
  });

  test('every language has keyword completion from its grammar', () {
    final missing = [
      for (final l in languages)
        if (languageKeywords(l.id, l.hl).isEmpty) l.id,
    ];
    // Data formats have no keywords to offer; their words still complete.
    expect(missing.where((m) => !{'json', 'markdown', 'csv'}.contains(m)), isEmpty);
    final cpp = grammarKeywords('cpp').map((i) => i.label).toSet();
    expect(cpp, containsAll(['return', 'class', 'namespace', 'template', 'int']));
    final py = grammarKeywords('python').map((i) => i.label).toSet();
    expect(py, containsAll(['def', 'import', 'return', 'lambda']));
    final gd = languageKeywords('gdscript', 'python').map((i) => i.label).toSet();
    expect(gd, containsAll(['func', 'extends', '_ready', 'def']));
    final js = grammarKeywords('javascript').map((i) => i.label).toSet();
    expect(js, containsAll(['function', 'const', 'return', 'async']));
  });

  testWidgets('suggestions without any language server: keywords, own identifiers, snippets', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(Builder(builder: (c) => (ctx = c, const SizedBox()).$2));
    const source = 'int computeTotal(int a) { return a; }\n';
    final b = LspPromptsBuilder(
      client: () => null,
      uri: () => 'file:///a.cpp',
      languageId: () => 'cpp',
      highlightId: () => 'cpp',
      texts: () => [source],
    );
    List<String> labels(String line) {
      final v = b.build(
        ctx,
        CodeLine(line),
        CodeLineSelection.collapsed(index: 0, offset: line.length),
      );
      return v == null ? [] : [for (final p in v.prompts) p.word];
    }

    expect(labels('  ret'), contains('return'));
    expect(labels('  comp'), contains('computeTotal'));
    expect(labels('  fo'), contains('for'));
    expect(labels('  na'), contains('namespace'));
    expect(labels('  r'), isEmpty, reason: 'one letter: no popup, Enter stays Enter');
    expect(labels('  x = 42'), isEmpty, reason: 'numbers are not completed');
    expect(labels('  return'), isNot(contains('return')), reason: 'never offers the word already typed');

    final forPrompt = b
        .build(ctx, const CodeLine('fo'), const CodeLineSelection.collapsed(index: 0, offset: 2))!
        .prompts
        .firstWhere((p) => p.word == 'for');
    final r = forPrompt.autocomplete;
    expect(r.word, startsWith('for (int i = 0; i <'));
    expect(r.word.substring(r.selection.start, r.selection.end), 'i');
  });

  testWidgets('top bar undo / redo', (tester) async {
    final c = CodeLineEditingController.fromText('hello');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkbenchTopBar(
            projectName: 'p',
            crumbs: const ['a.c'],
            onMenu: null,
            onCrumbs: () {},
            onRun: () {},
            onPalette: () {},
            menu: const SizedBox(),
            editing: c,
          ),
        ),
      ),
    );
    IconButton btn(String tip) => tester.widget<IconButton>(find.widgetWithIcon(IconButton, tip == 'u' ? Icons.undo_rounded : Icons.redo_rounded));
    expect(btn('u').onPressed, isNull, reason: 'nothing to undo yet');
    c.selection = const CodeLineSelection.collapsed(index: 0, offset: 5);
    c.replaceSelection(' world');
    await tester.pump();
    expect(btn('u').onPressed, isNotNull);
    await tester.tap(find.byIcon(Icons.undo_rounded));
    await tester.pump();
    expect(c.text, 'hello');
    await tester.tap(find.byIcon(Icons.redo_rounded));
    await tester.pump();
    expect(c.text, 'hello world');
  });
}
