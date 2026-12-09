import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/editor_widgets.dart';
import 'package:mobcode/ui/widgets/safe_listenable_builder.dart';
import 'package:re_editor/re_editor.dart';
import 'package:mobcode/l10n.dart';

/// Regression: selecting PART of the code with the finger, then copy / cut.
void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  testWidgets('long-press + drag selects a part; Copier copies exactly it; Couper removes only it', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    const text = 'alpha beta gamma delta\nsecond line here\n';
    final c = CodeLineEditingController.fromText(text);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: CodeEditor(
                  controller: c,
                  style: const CodeEditorStyle(fontSize: 20),
                ),
              ),
              Positioned(
                top: 300,
                right: 8,
                child: SafeListenableBuilder(
                  listenable: c,
                  builder: (_) =>
                      c.selection.isCollapsed ? const SizedBox.shrink() : SelectionActionBar(controller: c),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final origin = tester.getTopLeft(find.byType(CodeEditor));
    // Long-press on "beta" (first line), then drag right to extend.
    final start = origin + const Offset(80, 12);
    final g = await tester.startGesture(start, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 700));
    final word = c.selectedText;
    expect(word, isNotEmpty, reason: 'long-press selects a word');
    expect(text.contains(word) && !word.contains('\n'), isTrue);
    await g.moveBy(const Offset(90, 0));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(milliseconds: 300));
    final part = c.selectedText;
    expect(part.length, greaterThan(word.length), reason: 'drag extends the selection');
    expect(part.length, lessThan(text.length), reason: 'only a part');

    await tester.tap(find.text('Copier'));
    await tester.pump();
    expect(clipboard, part, reason: 'exactly the selected part');

    await tester.tap(find.text('Couper'));
    await tester.pump();
    expect(c.text, text.replaceFirst(part, ''), reason: 'only the selection is removed');
    expect(clipboard, part);

    // Stop the caret blink (re_editor's timer outlives a focused editor).
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
