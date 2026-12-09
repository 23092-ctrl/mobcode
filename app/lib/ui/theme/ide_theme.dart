import 'package:flutter/material.dart';

/// MobCode design tokens. One dark palette (JetBrains "New UI" family), one
/// accent, semantic colors for diagnostics/git, and the code font.
abstract final class Ide {
  // Surfaces, from back to front.
  static const editor = Color(0xFF1E1F22);
  static const panel = Color(0xFF2B2D30);
  static const panelHigh = Color(0xFF393B40);
  static const activity = Color(0xFF2B2D30);
  static const border = Color(0xFF1A1B1E);
  static const divider = Color(0xFF393B40);
  static const selection = Color(0xFF214283);
  static const hover = Color(0xFF35373B);
  static const currentLine = Color(0xFF26282E);

  // Text.
  static const text = Color(0xFFDFE1E5);
  static const textMuted = Color(0xFF9DA0A8);
  static const textFaint = Color(0xFF6F737A);

  // Accent & semantics.
  static const accent = Color(0xFF3574F0);
  static const accentSoft = Color(0xFF2E436E);
  static const success = Color(0xFF5FB865);
  static const warning = Color(0xFFF2C55C);
  static const error = Color(0xFFF75464);
  static const info = Color(0xFF3592C4);
  static const modified = Color(0xFF70AEFF);
  static const added = Color(0xFF73BD79);

  static const codeFont = 'JetBrainsMono';
  static const codeFallback = ['monospace', 'Roboto Mono', 'Droid Sans Mono'];

  // Metrics (dp). Touch targets stay ≥ 40 even in the dense chrome.
  static const topBar = 48.0;
  static const tabBar = 38.0;
  static const statusBar = 26.0;
  static const activityBar = 52.0;
  static const radius = 8.0;

  static TextStyle code({double size = 13.5, Color color = text, FontWeight weight = FontWeight.w400}) => TextStyle(
    fontFamily: codeFont,
    fontFamilyFallback: codeFallback,
    fontSize: size,
    color: color,
    fontWeight: weight,
  );

  static const label = TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: textMuted);

  static ThemeData theme() {
    final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark).copyWith(
      primary: accent,
      onPrimary: Colors.white,
      surface: panel,
      onSurface: text,
      surfaceContainerLowest: editor,
      surfaceContainerLow: editor,
      surfaceContainer: panel,
      surfaceContainerHigh: panelHigh,
      surfaceContainerHighest: panelHigh,
      onSurfaceVariant: textMuted,
      outline: divider,
      outlineVariant: divider,
      error: error,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: editor,
      canvasColor: panel,
      dividerColor: divider,
      visualDensity: VisualDensity.compact,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: const AppBarTheme(
        backgroundColor: panel,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: text),
      ),
      dividerTheme: const DividerThemeData(color: divider, thickness: 1, space: 1),
      drawerTheme: const DrawerThemeData(backgroundColor: panel, shape: RoundedRectangleBorder()),
      dialogTheme: DialogThemeData(
        backgroundColor: panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: divider),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: panel,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: panelHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        textStyle: const TextStyle(fontSize: 14, color: text),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: panelHigh,
        contentTextStyle: const TextStyle(color: text),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: editor,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textFaint),
      ),
      listTileTheme: const ListTileThemeData(iconColor: textMuted, textColor: text, dense: true),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: panelHigh, borderRadius: BorderRadius.circular(6)),
        textStyle: const TextStyle(color: text, fontSize: 12),
      ),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: accent, selectionColor: selection),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.18)),
        radius: const Radius.circular(4),
        thickness: const WidgetStatePropertyAll(5),
      ),
    );
  }
}

/// Syntax colors tuned for [Ide.editor] (JetBrains Dark family): keywords
/// orange, strings green, numbers cyan, functions blue, comments grey.
const mobcodeSyntaxTheme = <String, TextStyle>{
  'root': TextStyle(color: Color(0xFFBCBEC4), backgroundColor: Ide.editor),
  'comment': TextStyle(color: Color(0xFF7A7E85), fontStyle: FontStyle.italic),
  'quote': TextStyle(color: Color(0xFF7A7E85), fontStyle: FontStyle.italic),
  'doctag': TextStyle(color: Color(0xFF67A37C)),
  'keyword': TextStyle(color: Color(0xFFCF8E6D)),
  'selector-tag': TextStyle(color: Color(0xFFCF8E6D)),
  'literal': TextStyle(color: Color(0xFFCF8E6D)),
  'built_in': TextStyle(color: Color(0xFF8888C6)),
  'type': TextStyle(color: Color(0xFF6FAFBD)),
  'title.class_': TextStyle(color: Color(0xFF6FAFBD)),
  'class-title': TextStyle(color: Color(0xFF6FAFBD)),
  'title': TextStyle(color: Color(0xFF56A8F5)),
  'title.function_': TextStyle(color: Color(0xFF56A8F5)),
  'function': TextStyle(color: Color(0xFF56A8F5)),
  'string': TextStyle(color: Color(0xFF6AAB73)),
  'regexp': TextStyle(color: Color(0xFF42C3D4)),
  'number': TextStyle(color: Color(0xFF2AACB8)),
  'symbol': TextStyle(color: Color(0xFF2AACB8)),
  'variable': TextStyle(color: Color(0xFFC77DBB)),
  'template-variable': TextStyle(color: Color(0xFFC77DBB)),
  'params': TextStyle(color: Color(0xFFBCBEC4)),
  'property': TextStyle(color: Color(0xFFC77DBB)),
  'attr': TextStyle(color: Color(0xFFBABABA)),
  'attribute': TextStyle(color: Color(0xFFBABABA)),
  'tag': TextStyle(color: Color(0xFFD5B778)),
  'name': TextStyle(color: Color(0xFFD5B778)),
  'selector-class': TextStyle(color: Color(0xFFD5B778)),
  'selector-id': TextStyle(color: Color(0xFFD5B778)),
  'meta': TextStyle(color: Color(0xFFB3AE60)),
  'meta keyword': TextStyle(color: Color(0xFFB3AE60)),
  'meta-string': TextStyle(color: Color(0xFF6AAB73)),
  'subst': TextStyle(color: Color(0xFFBCBEC4)),
  'section': TextStyle(color: Color(0xFF56A8F5), fontWeight: FontWeight.bold),
  'bullet': TextStyle(color: Color(0xFFCF8E6D)),
  'link': TextStyle(color: Color(0xFF548AF7), decoration: TextDecoration.underline),
  'addition': TextStyle(color: Color(0xFF73BD79)),
  'deletion': TextStyle(color: Color(0xFFF75464)),
  'emphasis': TextStyle(fontStyle: FontStyle.italic),
  'strong': TextStyle(fontWeight: FontWeight.bold),
  'operator': TextStyle(color: Color(0xFFBCBEC4)),
  'punctuation': TextStyle(color: Color(0xFFBCBEC4)),
};
