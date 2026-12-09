import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/debug/dap_client.dart';
import 'package:mobcode/debug/debug_session.dart';
import 'package:mobcode/ui/workbench/debug_view.dart';
import 'package:re_editor/re_editor.dart';
import 'package:mobcode/l10n.dart';

void main() {
  // These assertions check the French UI strings.
  setUpAll(() => appLanguage.value = 'fr');
  testWidgets('tapping the margin toggles a breakpoint on that line', (tester) async {
    final bps = ValueNotifier<Set<int>>({});
    final exec = ValueNotifier<int?>(null);
    final c = CodeLineEditingController.fromText('a\nb\nc\nd');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CodeEditor(
            controller: c,
            style: const CodeEditorStyle(fontSize: 20),
            indicatorBuilder: (context, editing, chunk, notifier) => BreakpointGutter(
              notifier: notifier,
              breakpoints: bps,
              execLine: exec,
              onToggle: (l) => bps.value = {...bps.value}..toggle(l),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final gutter = tester.getTopLeft(find.byType(BreakpointGutter));
    final lineH = tester.getSize(find.byType(CodeEditor)).height; // only the ratio matters below
    expect(lineH, greaterThan(0));
    expect(tester.getSize(find.byType(BreakpointGutter)).height, greaterThan(100), reason: 'tappable on every line');
    await tester.tapAt(gutter + const Offset(8, 4)); // first line (top padding counts)
    await tester.pump();
    expect(bps.value, {0});
    await tester.tapAt(gutter + const Offset(8, 75)); // third line
    await tester.pump();
    expect(bps.value, {0, 2});
    bps.value = {0};
    await tester.tapAt(gutter + const Offset(8, 4));
    await tester.pump();
    expect(bps.value, isEmpty);
    // Stop the caret blink (re_editor's timer outlives a focused editor).
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('toolbar: step buttons only while stopped', (tester) async {
    final input = StreamController<List<int>>();
    final out = StreamController<List<int>>();
    final s = DebugSession(DapPeer(input.stream, out.sink), name: 'GDB', kill: () {});
    s.state = DebugState.running;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DebugToolbar(session: s, onRestart: () {}))));
    IconButton btn(String tip) =>
        tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton)));
    expect(btn('Pas à pas principal (F10)').onPressed, isNull);
    expect(find.byTooltip('Pause'), findsOneWidget);
    s.state = DebugState.stopped;
    s.notifyListeners();
    await tester.pump();
    expect(btn('Pas à pas principal (F10)').onPressed, isNotNull);
    expect(find.byTooltip('Continuer (F5)'), findsOneWidget);
    await input.close();
  });
}

extension on Set<int> {
  void toggle(int v) => this.contains(v) ? remove(v) : add(v);
}
