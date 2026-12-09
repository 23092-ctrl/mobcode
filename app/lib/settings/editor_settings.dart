import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class EditorSettings {
  final double fontSize;
  final bool wordWrap;
  final int tabSize;
  final bool autoSave;
  final bool lineNumbers;
  final bool autoCloseBrackets;
  final bool formatOnSave;
  final String editorTheme;

  const EditorSettings({
    this.fontSize = 13.5,
    this.wordWrap = false,
    this.tabSize = 4,
    this.autoSave = true,
    this.lineNumbers = true,
    this.autoCloseBrackets = true,
    this.formatOnSave = false,
    this.editorTheme = 'mobcode',
  });

  static const minFont = 9.0;
  static const maxFont = 28.0;

  EditorSettings copyWith({
    double? fontSize,
    bool? wordWrap,
    int? tabSize,
    bool? autoSave,
    bool? lineNumbers,
    bool? autoCloseBrackets,
    bool? formatOnSave,
    String? editorTheme,
  }) => EditorSettings(
    fontSize: (fontSize ?? this.fontSize).clamp(minFont, maxFont),
    wordWrap: wordWrap ?? this.wordWrap,
    tabSize: tabSize ?? this.tabSize,
    autoSave: autoSave ?? this.autoSave,
    lineNumbers: lineNumbers ?? this.lineNumbers,
    autoCloseBrackets: autoCloseBrackets ?? this.autoCloseBrackets,
    formatOnSave: formatOnSave ?? this.formatOnSave,
    editorTheme: editorTheme ?? this.editorTheme,
  );

  Map<String, Object> toJson() => {
    'fontSize': fontSize,
    'wordWrap': wordWrap,
    'tabSize': tabSize,
    'autoSave': autoSave,
    'lineNumbers': lineNumbers,
    'autoCloseBrackets': autoCloseBrackets,
    'formatOnSave': formatOnSave,
    'editorTheme': editorTheme,
  };

  factory EditorSettings.fromJson(Map<String, dynamic> j) {
    const d = EditorSettings();
    return EditorSettings(
      fontSize: ((j['fontSize'] as num?)?.toDouble() ?? d.fontSize).clamp(minFont, maxFont),
      wordWrap: j['wordWrap'] as bool? ?? d.wordWrap,
      tabSize: (j['tabSize'] as num?)?.toInt() ?? d.tabSize,
      autoSave: j['autoSave'] as bool? ?? d.autoSave,
      lineNumbers: j['lineNumbers'] as bool? ?? d.lineNumbers,
      autoCloseBrackets: j['autoCloseBrackets'] as bool? ?? d.autoCloseBrackets,
      formatOnSave: j['formatOnSave'] as bool? ?? d.formatOnSave,
      editorTheme: j['editorTheme'] as String? ?? d.editorTheme,
    );
  }
}

/// App-wide editor settings, persisted. Writes are debounced (pinch-zoom
/// changes the font size many times per second).
class EditorSettingsStore extends ValueNotifier<EditorSettings> {
  EditorSettingsStore([super.value = const EditorSettings()]);

  static const _key = 'editor_settings';
  Timer? _saveTimer;

  static Future<EditorSettingsStore> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) return EditorSettingsStore(EditorSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>));
    } catch (_) {
      // Corrupt or unavailable storage: defaults.
    }
    return EditorSettingsStore();
  }

  void update(EditorSettings Function(EditorSettings) change) {
    value = change(value);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () async {
      try {
        await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(value.toJson()));
      } catch (_) {}
    });
  }
}
