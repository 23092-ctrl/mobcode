import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import '../../debug/debug_session.dart';
import '../theme/ide_theme.dart';
import '../widgets/safe_listenable_builder.dart';
import '../../l10n.dart';

/// Margin column: breakpoints (tap a line to toggle) and the line where the
/// debugger is stopped.
class BreakpointGutter extends StatelessWidget {
  final CodeIndicatorValueNotifier notifier;
  final ValueListenable<Set<int>> breakpoints; // 0-based lines
  final ValueListenable<int?> execLine; // 0-based
  final ValueChanged<int> onToggle;
  const BreakpointGutter({
    super.key,
    required this.notifier,
    required this.breakpoints,
    required this.execLine,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapUp: (d) {
      final v = notifier.value;
      if (v == null || v.paragraphs.isEmpty) return;
      // Nearest line: a finger is wider than the gap between two lines.
      final y = d.localPosition.dy;
      final p = v.paragraphs.reduce(
        (a, b) => (a.top + a.height / 2 - y).abs() <= (b.top + b.height / 2 - y).abs() ? a : b,
      );
      onToggle(p.index);
    },
    // Full height: the column must receive taps on every visible line.
    child: SizedBox(
      width: 16,
      height: double.infinity,
      child: CustomPaint(painter: _BreakpointPainter(notifier, breakpoints, execLine)),
    ),
  );
}

class _BreakpointPainter extends CustomPainter {
  final CodeIndicatorValueNotifier notifier;
  final ValueListenable<Set<int>> breakpoints;
  final ValueListenable<int?> execLine;
  _BreakpointPainter(this.notifier, this.breakpoints, this.execLine)
    : super(repaint: Listenable.merge([notifier, breakpoints, execLine]));

  @override
  void paint(Canvas canvas, Size size) {
    final v = notifier.value;
    if (v == null) return;
    final bps = breakpoints.value;
    final exec = execLine.value;
    for (final p in v.paragraphs) {
      final c = Offset(size.width / 2, p.top + p.height / 2);
      if (bps.contains(p.index)) canvas.drawCircle(c, 5, Paint()..color = const Color(0xFFE5484D));
      if (exec == p.index) {
        final path = Path()
          ..moveTo(c.dx - 5, c.dy - 6)
          ..lineTo(c.dx + 6, c.dy)
          ..lineTo(c.dx - 5, c.dy + 6)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFF2C55C));
      }
    }
  }

  @override
  bool shouldRepaint(_BreakpointPainter old) => true;
}

/// Floating controls over the editor while a session runs.
class DebugToolbar extends StatelessWidget {
  final DebugSession session;
  final VoidCallback onRestart;
  const DebugToolbar({super.key, required this.session, required this.onRestart});

  @override
  Widget build(BuildContext context) => SafeListenableBuilder(
    listenable: session,
    builder: (context) {
      if (session.state == DebugState.terminated) return const SizedBox.shrink();
      final stopped = session.state == DebugState.stopped;
      Widget b(IconData i, String tip, VoidCallback? f, {Color? color}) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: f,
        icon: Icon(i, size: 20, color: f == null ? Ide.textFaint : (color ?? Ide.text)),
      );
      return CodeEditorTapRegion(
        child: Material(
          color: Ide.panelHigh,
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (session.state == DebugState.starting)
                  const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else if (stopped)
                  b(Icons.play_arrow_rounded, tr('Continue (F5)', 'Continuer (F5)'), session.continue_, color: Ide.success)
                else
                  b(Icons.pause_rounded, 'Pause', session.pause, color: Ide.warning),
                b(Icons.redo_rounded, tr('Step over (F10)', 'Pas à pas principal (F10)'), stopped ? session.stepOver : null),
                b(Icons.south_rounded, tr('Step into (F11)', 'Pas à pas détaillé (F11)'), stopped ? session.stepIn : null),
                b(Icons.north_rounded, tr('Step out (Shift+F11)', 'Pas à pas sortant (Maj+F11)'), stopped ? session.stepOut : null),
                b(Icons.restart_alt_rounded, tr('Restart', 'Redémarrer'), onRestart),
                b(Icons.stop_rounded, tr('Stop (Shift+F5)', 'Arrêter (Maj+F5)'), session.stop, color: Ide.error),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Side panel: variables, call stack, breakpoints.
class DebugSideView extends StatelessWidget {
  final DebugSession? session;
  final Map<String, Set<int>> breakpoints; // path → 0-based lines
  final void Function(String path, int line) onOpen;
  final void Function(String path, int line) onRemoveBreakpoint;
  final VoidCallback onStart;
  final String Function(String path) relative;
  const DebugSideView({
    super.key,
    required this.session,
    required this.breakpoints,
    required this.onOpen,
    required this.onRemoveBreakpoint,
    required this.onStart,
    required this.relative,
  });

  @override
  Widget build(BuildContext context) {
    final s = session;
    final body = s == null
        ? _idle()
        : SafeListenableBuilder(
            listenable: s,
            builder: (context) => ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                _status(s),
                _header(tr('VARIABLES', 'VARIABLES')),
                if (s.state != DebugState.stopped)
                  _hint(s.state == DebugState.running ? tr('Running…', 'En cours d\'exécution…') : tr('Available when stopped at a breakpoint', 'Disponible à l\'arrêt sur un point d\'arrêt'))
                else
                  for (final (name, ref) in s.scopes) _VariableNode(session: s, name: name, value: '', reference: ref, depth: 0, initiallyOpen: ref == s.scopes.first.$2),
                _header('PILE D\'APPELS'),
                for (var i = 0; i < s.frames.length; i++)
                  InkWell(
                    onTap: () async {
                      await s.selectFrame(i);
                      final f = s.frames[i];
                      if (f.path != null) onOpen(f.path!, f.line - 1);
                    },
                    child: Container(
                      color: i == s.selectedFrame ? Ide.accentSoft : null,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(s.frames[i].name, overflow: TextOverflow.ellipsis, style: Ide.code(size: 12.5)),
                          ),
                          if (s.frames[i].path != null)
                            Text(
                              '${s.frames[i].path!.split('/').last}:${s.frames[i].line}',
                              style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                            ),
                        ],
                      ),
                    ),
                  ),
                _breakpointList(),
              ],
            ),
          );
    return body;
  }

  Widget _idle() => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: onStart,
          icon: const Icon(Icons.bug_report_rounded),
          label: Text(tr('Debug the open file', 'Déboguer le fichier ouvert')),
        ),
      ),
      _hint(tr('Tap the left margin of a line to set a breakpoint.\nC, C++, Rust (GDB) · Python (debugpy) · JavaScript, TypeScript (js-debug)', 'Touchez la marge à gauche d\'une ligne pour poser un point d\'arrêt.\nC, C++, Rust (GDB) · Python (debugpy) · JavaScript, TypeScript (js-debug)')),
      _breakpointList(),
    ],
  );

  Widget _status(DebugSession s) {
    final (text, color) = switch (s.state) {
      DebugState.starting => (tr('Starting…', 'Démarrage…'), Ide.textMuted),
      DebugState.running => (tr('Running', 'En cours d\'exécution'), Ide.success),
      DebugState.stopped => (tr('Paused${s.stopReason == null ? '' : ' (${_reason(s.stopReason!)})'}', 'En pause${s.stopReason == null ? '' : ' (${_reason(s.stopReason!)})'}'), Ide.warning),
      DebugState.terminated => (tr('Session ended', 'Session terminée'), Ide.textFaint),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Row(
        children: [
          Icon(Icons.circle, size: 9, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text('${s.name} · $text', style: TextStyle(fontSize: 13, color: color))),
        ],
      ),
    );
  }

  static String _reason(String r) => switch (r) {
    'breakpoint' => tr('breakpoint', 'point d\'arrêt'),
    'step' => tr('step', 'pas à pas'),
    'pause' => 'pause',
    'exception' => 'exception',
    'entry' => tr('entry', 'entrée'),
    _ => r,
  };

  Widget _breakpointList() {
    final all = [
      for (final MapEntry(key: path, value: lines) in breakpoints.entries)
        for (final l in lines.toList()..sort()) (path, l),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(tr('BREAKPOINTS', 'POINTS D\'ARRÊT')),
        if (all.isEmpty) _hint(tr('None', 'Aucun')),
        for (final (path, line) in all)
          InkWell(
            onTap: () => onOpen(path, line),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
              child: Row(
                children: [
                  const Icon(Icons.circle, size: 10, color: Color(0xFFE5484D)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${relative(path)}:${line + 1}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('Remove', 'Retirer'),
                    onPressed: () => onRemoveBreakpoint(path, line),
                    icon: const Icon(Icons.close_rounded, size: 16),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static Widget _header(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
    child: Text(t, style: Ide.label.copyWith(fontSize: 10.5)),
  );

  static Widget _hint(String t) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: Text(t, style: const TextStyle(fontSize: 12.5, color: Ide.textFaint)),
  );
}

/// A variable (or scope) row, expanding lazily into its children.
class _VariableNode extends StatefulWidget {
  final DebugSession session;
  final String name, value;
  final String? type;
  final int reference, depth;
  final bool initiallyOpen;
  const _VariableNode({
    required this.session,
    required this.name,
    required this.value,
    required this.reference,
    required this.depth,
    this.type,
    this.initiallyOpen = false,
  });

  @override
  State<_VariableNode> createState() => _VariableNodeState();
}

class _VariableNodeState extends State<_VariableNode> {
  late bool open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final kids = open && widget.reference > 0 ? widget.session.variables(widget.reference) : null;
    if (open && widget.reference > 0 && kids == null) widget.session.loadVariables(widget.reference);
    final scope = widget.depth == 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: widget.reference > 0 ? () => setState(() => open = !open) : null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(8.0 + widget.depth * 12, 4, 10, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  child: widget.reference > 0
                      ? Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 16, color: Ide.textMuted)
                      : null,
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: widget.name,
                          style: TextStyle(color: scope ? Ide.text : const Color(0xFFC77DBB), fontWeight: scope ? FontWeight.w600 : null),
                        ),
                        if (!scope) ...[
                          const TextSpan(text: ' = ', style: TextStyle(color: Ide.textFaint)),
                          TextSpan(text: widget.value, style: const TextStyle(color: Color(0xFF6AAB73))),
                        ],
                      ],
                    ),
                    style: Ide.code(size: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (kids != null)
          for (final v in kids)
            _VariableNode(session: widget.session, name: v.name, value: v.value, type: v.type, reference: v.reference, depth: widget.depth + 1),
      ],
    );
  }
}

/// Debug console: program output and expression evaluation.
class DebugConsoleView extends StatefulWidget {
  final DebugSession? session;
  const DebugConsoleView({super.key, required this.session});
  @override
  State<DebugConsoleView> createState() => _DebugConsoleViewState();
}

class _DebugConsoleViewState extends State<DebugConsoleView> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    if (s == null) {
      return Center(
        child: Text(tr('No debug session', 'Aucune session de débogage'), style: TextStyle(color: Ide.textFaint, fontSize: 13)),
      );
    }
    return SafeListenableBuilder(
      listenable: s,
      builder: (context) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
        return Column(
          children: [
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(8),
                itemCount: s.console.length,
                itemBuilder: (_, i) {
                  final l = s.console[i];
                  final color = switch (l.category) {
                    'stderr' || 'error' => Ide.error,
                    'input' => Ide.accent,
                    'result' => const Color(0xFF6AAB73),
                    'console' => Ide.textFaint,
                    _ => Ide.text,
                  };
                  return SelectableText(l.text.replaceAll(RegExp(r'\n$'), ''), style: Ide.code(size: 12, color: color));
                },
              ),
            ),
            Container(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Ide.border))),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextField(
                controller: _input,
                style: Ide.code(size: 13),
                enabled: s.state != DebugState.terminated,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: tr('Evaluate an expression (gdb: -exec <command>)', 'Évaluer une expression (gdb : -exec <commande>)'),
                  prefixIcon: Icon(Icons.chevron_right_rounded, size: 18),
                ),
                onSubmitted: (v) {
                  if (v.trim().isEmpty) return;
                  s.evaluate(v.trim());
                  _input.clear();
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
