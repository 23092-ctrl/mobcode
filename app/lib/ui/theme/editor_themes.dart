import 'package:flutter/painting.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:re_highlight/styles/github.dart';
import 'package:re_highlight/styles/intellij-light.dart';
import 'package:re_highlight/styles/monokai-sublime.dart';
import 'package:re_highlight/styles/night-owl.dart';
import 'package:re_highlight/styles/nord.dart';
import 'package:re_highlight/styles/tokyo-night-dark.dart';
import 'package:re_highlight/styles/tokyo-night-light.dart';
import 'package:re_highlight/styles/vs2015.dart';
import 'package:re_highlight/styles/xcode.dart';

import 'ide_theme.dart';

/// A code colour scheme and the editor surfaces that go with it.
class EditorTheme {
  final String id, label;
  final Map<String, TextStyle> syntax;
  final bool light;
  const EditorTheme(this.id, this.label, this.syntax, {this.light = false});

  Color get background => syntax['root']?.backgroundColor ?? Ide.editor;
  Color get text => syntax['root']?.color ?? const Color(0xFFBCBEC4);
  Color get currentLine => light ? const Color(0x0F000000) : const Color(0x14FFFFFF);
  Color get selection => light ? const Color(0x553574F0) : Ide.selection;
  Color get cursor => light ? const Color(0xFF1F2328) : const Color(0xFFCED0D6);
  Color get lineNumber => light ? const Color(0xFF9198A1) : Ide.textFaint;
  Color get lineNumberFocused => light ? const Color(0xFF59636E) : Ide.textMuted;
}

const editorThemes = <EditorTheme>[
  EditorTheme('mobcode', 'MobCode (Darcula)', mobcodeSyntaxTheme),
  EditorTheme('one-dark', 'One Dark', atomOneDarkTheme),
  EditorTheme('github-dark', 'GitHub Dark', githubDarkTheme),
  EditorTheme('tokyo-night', 'Tokyo Night', tokyoNightDarkTheme),
  EditorTheme('monokai', 'Monokai', monokaiSublimeTheme),
  EditorTheme('nord', 'Nord', nordTheme),
  EditorTheme('night-owl', 'Night Owl', nightOwlTheme),
  EditorTheme('vs-dark', 'Visual Studio Dark', vs2015Theme),
  EditorTheme('github-light', 'GitHub Light', githubTheme, light: true),
  EditorTheme('one-light', 'One Light', atomOneLightTheme, light: true),
  EditorTheme('intellij-light', 'IntelliJ Light', intellijLightTheme, light: true),
  EditorTheme('xcode', 'Xcode', xcodeTheme, light: true),
  EditorTheme('tokyo-light', 'Tokyo Night Light', tokyoNightLightTheme, light: true),
];

EditorTheme editorThemeById(String? id) =>
    editorThemes.firstWhere((t) => t.id == id, orElse: () => editorThemes.first);
