import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../lsp/lsp_client.dart';
import '../../run/problem_matcher.dart';
import '../../run/terminal_session.dart';
import '../lsp_widgets.dart' show severityColor;
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import '../../debug/debug_session.dart';
import 'debug_view.dart';
import 'open_doc.dart';
import 'preview_view.dart';
import '../../l10n.dart';
import '../../run/lan_share.dart';

enum BottomView { terminal, problems, debug, preview }

const ideTerminalTheme = TerminalTheme(
  cursor: Color(0xFFCED0D6),
  selection: Color(0x663574F0),
  foreground: Color(0xFFDFE1E5),
  background: Ide.editor,
  black: Color(0xFF1E1F22),
  red: Color(0xFFF75464),
  green: Color(0xFF5FB865),
  yellow: Color(0xFFF2C55C),
  blue: Color(0xFF548AF7),
  magenta: Color(0xFFC77DBB),
  cyan: Color(0xFF2AACB8),
  white: Color(0xFFDFE1E5),
  brightBlack: Color(0xFF6F737A),
  brightRed: Color(0xFFFF7A87),
  brightGreen: Color(0xFF89D08C),
  brightYellow: Color(0xFFFFDB82),
  brightBlue: Color(0xFF7CA6FF),
  brightMagenta: Color(0xFFE0A0D6),
  brightCyan: Color(0xFF5FD3DE),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFF2C55C),
  searchHitBackgroundCurrent: Color(0xFF5FB865),
  searchHitForeground: Color(0xFF1E1F22),
);

/// Bottom panel: TERMINAL (one tab per session) and PROBLEMS.
class BottomPanel extends StatelessWidget {
  final BottomView view;
  final ValueChanged<BottomView> onView;
  final VoidCallback onHide;
  final List<TerminalSession> sessions;
  final int currentSession;
  final ValueChanged<int> onSelectSession;
  final ValueChanged<int> onCloseSession;
  final VoidCallback onNewShell;
  final List<OpenDoc> docs;
  final void Function(OpenDoc doc, Diagnostic d) onProblem;

  /// Active debug session (debug console tab).
  final DebugSession? debug;

  /// Errors printed by tasks (compilers, interpreters, tests).
  final void Function(TerminalSession s, BuildProblem p) onBuildProblem;
  final double fontSize;
  final FocusNode terminalFocus;

  /// Web preview: URL reachable from the phone, and the one the server printed.
  final Uri? previewUrl;
  final Uri? previewDisplay;
  final ShareController? share;

  const BottomPanel({
    super.key,
    required this.terminalFocus,
    this.previewUrl,
    this.previewDisplay,
    this.share,
    required this.view,
    required this.onView,
    required this.onHide,
    required this.sessions,
    required this.currentSession,
    required this.onSelectSession,
    required this.onCloseSession,
    required this.onNewShell,
    required this.docs,
    required this.onProblem,
    required this.onBuildProblem,
    this.debug,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    final problems =
        [
          for (final d in docs)
            for (final diag in d.diagnostics.value) (d, diag),
        ]..sort(
          (a, b) => a.$2.severity.index != b.$2.severity.index
              ? a.$2.severity.index - b.$2.severity.index
              : a.$2.range.start.line - b.$2.range.start.line,
        );
    final build = [
      for (final s in sessions)
        for (final p in s.problems) (s, p),
    ];
    return ColoredBox(
      color: Ide.editor,
      child: Column(
        children: [
          Container(
            height: 36,
            decoration: const BoxDecoration(
              color: Ide.panel,
              border: Border(
                top: BorderSide(color: Ide.border),
                bottom: BorderSide(color: Ide.border),
              ),
            ),
            child: Row(
              children: [
                _PanelTab(
                  label: 'TERMINAL',
                  selected: view == BottomView.terminal,
                  onTap: () => onView(BottomView.terminal),
                ),
                _PanelTab(
                  label: tr('PROBLEMS', 'PROBLÈMES'),
                  count: problems.length + build.length,
                  selected: view == BottomView.problems,
                  onTap: () => onView(BottomView.problems),
                ),
                if (debug != null)
                  _PanelTab(
                    label: tr('DEBUG', 'DÉBOGAGE'),
                    selected: view == BottomView.debug,
                    onTap: () => onView(BottomView.debug),
                  ),
                if (previewUrl != null)
                  _PanelTab(
                    label: tr('PREVIEW', 'APERÇU'),
                    selected: view == BottomView.preview,
                    onTap: () => onView(BottomView.preview),
                  ),
                const Spacer(),
                if (view == BottomView.terminal)
                  IconButton(
                    tooltip: tr('New terminal', 'Nouveau terminal'),
                    iconSize: 19,
                    onPressed: onNewShell,
                    icon: const Icon(Icons.add_rounded, color: Ide.textMuted),
                  ),
                IconButton(
                  tooltip: tr('Hide panel', 'Masquer le panneau'),
                  iconSize: 19,
                  onPressed: onHide,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Ide.textMuted),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (view) {
              BottomView.terminal => _terminal(context),
              BottomView.problems => _problems(problems, build),
              BottomView.debug => DebugConsoleView(session: debug),
              BottomView.preview =>
                previewUrl == null
                    ? const SizedBox.shrink()
                    : PreviewView(url: previewUrl!, displayUrl: previewDisplay ?? previewUrl!, share: share ?? ShareController()),
            },
          ),
        ],
      ),
    );
  }

  Widget _terminal(BuildContext context) {
    if (sessions.isEmpty) {
      return Center(
        child: OutlinedButton.icon(
          onPressed: onNewShell,
          icon: const Icon(Icons.terminal_rounded, size: 18),
          label: Text(tr('New terminal', 'Nouveau terminal')),
        ),
      );
    }
    final i = currentSession.clamp(0, sessions.length - 1);
    final session = sessions[i];
    return Column(
      children: [
        if (sessions.length > 1 || session.state != SessionState.running)
          SizedBox(
            height: 30,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (var k = 0; k < sessions.length; k++)
                  _SessionChip(
                    session: sessions[k],
                    selected: k == i,
                    onTap: () => onSelectSession(k),
                    onClose: () => onCloseSession(k),
                  ),
              ],
            ),
          ),
        Expanded(
          child: TerminalView(
            session.terminal,
            key: ObjectKey(session),
            theme: ideTerminalTheme,
            textStyle: TerminalStyle(fontSize: (fontSize - 1).clamp(9, 22), fontFamily: Ide.codeFont),
            padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
            // Focus only when the user taps the terminal: starting a task must
            // not pop the keyboard over the output.
            focusNode: terminalFocus,
          ),
        ),
        _TerminalKeys(session: session),
      ],
    );
  }

  Widget _buildProblem(TerminalSession s, BuildProblem p) => InkWell(
    onTap: () => onBuildProblem(s, p),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              p.severity == DiagnosticSeverity.error ? Icons.cancel_outlined : Icons.warning_amber_rounded,
              size: 16,
              color: severityColor(p.severity),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.message, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    FileIcon(p.path, size: 12),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${p.path.split('/').last} [${p.line}${p.column > 0 ? ', ${p.column}' : ''}]  · ${s.title}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _problems(List<(OpenDoc, Diagnostic)> problems, List<(TerminalSession, BuildProblem)> build) {
    if (problems.isEmpty && build.isEmpty) {
      return Center(
        child: Text(
          tr('No problems: none in open files or in task output.', 'Aucun problème : ni dans les fichiers ouverts, ni dans la sortie des tâches.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Ide.textFaint, fontSize: 13),
        ),
      );
    }
    return ListView.builder(
      itemCount: build.length + problems.length,
      itemBuilder: (_, i) {
        if (i < build.length) {
          final (s, p) = build[i];
          return _buildProblem(s, p);
        }
        final (doc, d) = problems[i - build.length];
        return InkWell(
          onTap: () => onProblem(doc, d),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    d.severity == DiagnosticSeverity.error
                        ? Icons.cancel_outlined
                        : d.severity == DiagnosticSeverity.warning
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline_rounded,
                    size: 16,
                    color: severityColor(d.severity),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          FileIcon(doc.name, size: 12),
                          const SizedBox(width: 5),
                          Text(
                            '${doc.name} [${d.range.start.line + 1}, ${d.range.start.character + 1}]',
                            style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                          ),
                          if (d.source != null)
                            Text(
                              '  ${d.source}${d.code == null ? '' : '(${d.code})'}',
                              style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PanelTab extends StatelessWidget {
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  const _PanelTab({required this.label, required this.selected, required this.onTap, this.count});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: selected ? Ide.accent : Colors.transparent, width: 2)),
      ),
      alignment: Alignment.center,
      child: Row(
        children: [
          Text(label, style: Ide.label.copyWith(color: selected ? Ide.text : Ide.textFaint)),
          if (count != null && count! > 0) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: Ide.panelHigh, borderRadius: BorderRadius.circular(9)),
              child: Text('$count', style: const TextStyle(fontSize: 10.5, color: Ide.text)),
            ),
          ],
        ],
      ),
    ),
  );
}

class _SessionChip extends StatelessWidget {
  final TerminalSession session;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;
  const _SessionChip({required this.session, required this.selected, required this.onTap, required this.onClose});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final color = switch (session.state) {
        SessionState.running => Ide.info,
        SessionState.exited => session.exitCode == 0 ? Ide.success : Ide.error,
        SessionState.failed => Ide.error,
        SessionState.starting => Ide.textFaint,
      };
      return InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.fromLTRB(6, 4, 0, 2),
          padding: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(color: selected ? Ide.panelHigh : null, borderRadius: BorderRadius.circular(6)),
          child: Row(
            children: [
              Icon(
                session.state == SessionState.exited ? Icons.check_circle_outline : Icons.terminal_rounded,
                size: 13,
                color: color,
              ),
              const SizedBox(width: 5),
              Text(session.title, style: TextStyle(fontSize: 12, color: selected ? Ide.text : Ide.textMuted)),
              SizedBox(
                width: 26,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 13,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded, color: Ide.textFaint),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Keys phone keyboards lack, for the terminal.
class _TerminalKeys extends StatelessWidget {
  final TerminalSession session;
  const _TerminalKeys({required this.session});

  static const _keys = <(String, String)>[
    ('ESC', '\x1b'),
    ('TAB', '\t'),
    ('^C', '\x03'),
    ('^D', '\x04'),
    ('^L', '\x0c'),
    ('↑', '\x1b[A'),
    ('↓', '\x1b[B'),
    ('←', '\x1b[D'),
    ('→', '\x1b[C'),
    ('|', '|'),
    ('~', '~'),
    ('/', '/'),
    ('-', '-'),
    ('&', '&'),
  ];

  Future<void> _copy(BuildContext context) async {
    final text = session.copyText();
    await Clipboard.setData(ClipboardData(text: text));
    session.controller.clearSelection();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(duration: const Duration(seconds: 2), content: Text(tr('${text.split('\n').length} line(s) copied', '${text.split('\n').length} ligne(s) copiée(s)'))),
      );
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) session.terminal.paste(text);
  }

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    decoration: const BoxDecoration(
      color: Ide.panel,
      border: Border(top: BorderSide(color: Ide.border)),
    ),
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      children: [
        ListenableBuilder(
          listenable: session.controller,
          builder: (context, _) => _iconKey(
            session.controller.selection == null ? Icons.copy_all_rounded : Icons.content_copy_rounded,
            session.controller.selection == null ? tr('Copy all output', 'Copier toute la sortie') : tr('Copy selection', 'Copier la sélection'),
            () => _copy(context),
          ),
        ),
        _iconKey(Icons.content_paste_rounded, tr('Paste', 'Coller'), _paste),
        Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 9, horizontal: 4), color: Ide.divider),
        for (final (label, seq) in _keys)
          InkWell(
            onTap: () => session.send(seq),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              constraints: const BoxConstraints(minWidth: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(label, style: Ide.code(size: 13, color: Ide.textMuted)),
            ),
          ),
      ],
    ),
  );

  Widget _iconKey(IconData icon, String tip, VoidCallback onTap) => Tooltip(
    message: tip,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(minWidth: 42),
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: Ide.accent),
      ),
    ),
  );
}
