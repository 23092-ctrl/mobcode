import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/workspace/editorconfig.dart';

void main() {
  const ec = '''
root = true

[*]
indent_style = space
indent_size = 4
trim_trailing_whitespace = true
insert_final_newline = true

[*.{js,ts,json}]
indent_size = 2

[Makefile]
indent_style = tab

[src/legacy/**]
trim_trailing_whitespace = false
''';

  test('sections and globs', () {
    expect(resolveEditorConfig(ec, 'main.py').indentSize, 4);
    expect(resolveEditorConfig(ec, 'web/app.ts').indentSize, 2);
    expect(resolveEditorConfig(ec, 'Makefile').tabs, isTrue);
    expect(resolveEditorConfig(ec, 'src/legacy/old/x.c').trimTrailingWhitespace, isFalse);
    expect(resolveEditorConfig(ec, 'src/new.c').trimTrailingWhitespace, isTrue);
  });

  test('save rules', () {
    final c = resolveEditorConfig(ec, 'a.py');
    expect(applyEditorConfigOnSave('x = 1   \ny\t', c), 'x = 1\ny\n');
    expect(applyEditorConfigOnSave('x\n', resolveEditorConfig('[*]\ninsert_final_newline = false', 'a')), 'x');
  });
}
