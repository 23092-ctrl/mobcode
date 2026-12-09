import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:flutter/painting.dart';
import 'package:mobcode/ui/workbench/assist_bar.dart';
import 'package:mobcode/ui/workbench/diagnostic_spans.dart';
import 'package:mobcode/ui/workbench/edit_ops.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  test('toggle comment: adds at common indent, removes when all commented, keeps blank lines', () {
    final on = toggleLineComment(['  if (x) {', '', '    y();', '  }'], '//');
    expect(on, ['  // if (x) {', '', '  //   y();', '  // }']);
    expect(toggleLineComment(on, '//'), ['  if (x) {', '', '    y();', '  }']);
    expect(toggleLineComment(['# a', 'b'], '#'), ['# # a', '# b'], reason: 'mixed block gets commented');
    expect(toggleLineComment(['    print(1)'], '#'), ['    # print(1)']);
  });

  test('comment, duplicate and move work on the controller', () {
    final c = CodeLineEditingController.fromText('a\nb\nc');
    c.selection = const CodeLineSelection.collapsed(index: 1, offset: 1);
    toggleCommentAtSelection(c, '//');
    expect(c.text, 'a\n// b\nc');
    expect(c.selection.extentOffset, 4, reason: 'cursor follows the inserted token');
    toggleCommentAtSelection(c, '//');
    expect(c.text, 'a\nb\nc');

    duplicateSelectedLines(c);
    expect(c.text, 'a\nb\nb\nc');
    expect(c.selection.extentIndex, 2);

    c.selection = const CodeLineSelection.collapsed(index: 0, offset: 0);
    c.moveSelectionLinesDown();
    expect(c.text, 'b\na\nb\nc');
  });

  test('LSP edits apply from the end and undo in one step', () {
    final c = CodeLineEditingController.fromText('int main() {\n  printf("x");\n}');
    applyEditsToController(c, [
      (const LspRange(LspPosition(0, 0), LspPosition(0, 0)), '#include <stdio.h>\n'),
      (const LspRange(LspPosition(1, 10), LspPosition(1, 11)), 'y'),
    ]);
    expect(c.text, '#include <stdio.h>\nint main() {\n  printf("y");\n}');
    c.undo();
    expect(c.text, 'int main() {\n  printf("x");\n}', reason: 'one quick fix = one undo');
  });

  test('assist bar picks the most severe problem on the cursor line', () {
    const r = LspRange(LspPosition(3, 0), LspPosition(3, 5));
    const warn = Diagnostic(r, DiagnosticSeverity.warning, 'unused');
    const err = Diagnostic(r, DiagnosticSeverity.error, 'undefined');
    expect(diagnosticAtLine([warn, err], 3), err);
    expect(diagnosticAtLine([warn, err], 2), isNull);
  });

  test('workspace edits: documentChanges with file creation', () {
    final e = parseWorkspaceEdit({
      'documentChanges': [
        {'kind': 'create', 'uri': 'file:///p/Foo.java'},
        {
          'textDocument': {'uri': 'file:///p/Foo.java', 'version': null},
          'edits': [
            {
              'range': {
                'start': {'line': 0, 'character': 0},
                'end': {'line': 0, 'character': 0},
              },
              'newText': 'class Foo {}\n',
            },
          ],
        },
      ],
    });
    expect(e.keys, ['file:///p/Foo.java']);
    expect(applyTextEdits('', e['file:///p/Foo.java']!), 'class Foo {}\n');
  });

  test('Emmet at the cursor keeps indentation and lands inside the first element', () {
    final c = CodeLineEditingController.fromText('<body>\n  ul>li*2\n</body>');
    c.selection = const CodeLineSelection.collapsed(index: 1, offset: 9);
    expect(expandEmmetAtCursor(c), isTrue);
    expect(c.text, '<body>\n  <ul>\n    <li></li>\n    <li></li>\n  </ul>\n</body>');
    expect((c.selection.extentIndex, c.selection.extentOffset), (2, 8));
    c.undo();
    expect(c.text, '<body>\n  ul>li*2\n</body>', reason: 'one undo');
  });

  test('diagnostics become wavy underlines without losing syntax colours', () {
    const red = Color(0xFFFF0000);
    final span = const TextSpan(
      children: [
        TextSpan(text: 'int ', style: TextStyle(color: red)),
        TextSpan(text: 'x = y;'),
      ],
    );
    const d = Diagnostic(LspRange(LspPosition(0, 8), LspPosition(0, 9)), DiagnosticSeverity.error, 'undeclared y');
    final out = underlineRanges(span, diagnosticRangesOnLine([d], 0, 10));
    final leaves = out.children!.cast<TextSpan>();
    expect(leaves.map((l) => l.text).join(), 'int x = y;');
    expect(leaves.first.style!.color, red, reason: 'keyword colour kept');
    final y = leaves.firstWhere((l) => l.text == 'y');
    expect(y.style!.decorationStyle, TextDecorationStyle.wavy);
    expect(diagnosticRangesOnLine([d], 1, 10), isEmpty);
  });
}
