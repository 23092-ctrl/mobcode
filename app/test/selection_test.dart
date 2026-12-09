import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/ui/editor_widgets.dart';
import 'package:mobcode/ui/widgets/safe_listenable_builder.dart';
import 'package:re_editor/re_editor.dart';
import 'package:mobcode/l10n.dart';

/// Regression: "select all, then impossible to copy or cut".
void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  testWidgets('select all → Copier puts the whole text in the clipboard, Couper empties', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    const text = '#include <iostream>\nint main() {\n  return 0;\n}\n';
    final c = CodeLineEditingController.fromText(text);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SafeListenableBuilder(
                listenable: c,
                builder: (_) => c.selection.isCollapsed ? const SizedBox.shrink() : SelectionActionBar(controller: c),
              ),
              Expanded(child: CodeEditor(controller: c)),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Copier'), findsNothing, reason: 'no bar without selection');

    c.selectAll();
    await tester.pump();
    expect(find.text('Copier'), findsOneWidget);
    expect(find.text('Tout'), findsNothing, reason: 'already all selected');

    await tester.tap(find.text('Copier'));
    await tester.pump();
    expect(clipboard, text, reason: 'the whole file, not just the last line');

    await tester.tap(find.text('Couper'));
    await tester.pump();
    expect(c.text, isEmpty);
    expect(clipboard, isNotEmpty);

    c.paste();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(c.text, contains('int main()'), reason: 'paste restores');
  });
}
