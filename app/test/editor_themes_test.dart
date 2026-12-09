import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/settings/editor_settings.dart';
import 'package:mobcode/ui/theme/editor_themes.dart';

void main() {
  test('every theme has its surfaces and readable contrast', () {
    expect(editorThemes.map((t) => t.id).toSet().length, editorThemes.length, reason: 'unique ids');
    for (final t in editorThemes) {
      expect(t.syntax['root']?.backgroundColor, isNotNull, reason: t.id);
      final contrast = (t.background.computeLuminance() - t.text.computeLuminance()).abs();
      expect(contrast, greaterThan(0.3), reason: '${t.id} text readable');
      expect(t.light, t.background.computeLuminance() > 0.5, reason: '${t.id} light flag');
    }
    expect(editorThemeById('nope').id, 'mobcode');
  });

  test('theme choice persists', () {
    final s = const EditorSettings().copyWith(editorTheme: 'nord');
    expect(EditorSettings.fromJson(s.toJson()).editorTheme, 'nord');
  });
}
