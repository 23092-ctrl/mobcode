import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import '../../lsp/lsp_client.dart';
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import '../widgets/safe_listenable_builder.dart';
import 'open_doc.dart';
import '../../l10n.dart';

/// Top bar: navigation, breadcrumbs of the active file, primary actions.
class WorkbenchTopBar extends StatelessWidget {
  final String projectName;
  final List<String> crumbs; // path segments relative to the project root
  final VoidCallback? onMenu;
  final VoidCallback onCrumbs;
  final VoidCallback onRun;
  final VoidCallback onPalette;
  final Widget menu;

  /// Active editor: undo/redo stay one tap away (not hidden in a menu).
  final CodeLineEditingController? editing;

  const WorkbenchTopBar({
    this.editing,
    super.key,
    required this.projectName,
    required this.crumbs,
    required this.onMenu,
    required this.onCrumbs,
    required this.onRun,
    required this.onPalette,
    required this.menu,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: Ide.topBar,
      decoration: const BoxDecoration(
        color: Ide.panel,
        border: Border(bottom: BorderSide(color: Ide.border)),
      ),
      child: Row(
        children: [
          if (onMenu != null)
            IconButton(tooltip: tr('Explorer', 'Explorateur'), onPressed: onMenu, icon: const Icon(Icons.menu_rounded, size: 22))
          else
            const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: onCrumbs,
              borderRadius: BorderRadius.circular(6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true, // keep the file name visible on long paths
                child: Row(
                  children: [
                    Text(projectName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    for (var i = 0; i < crumbs.length; i++) ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 3),
                        child: Icon(Icons.chevron_right_rounded, size: 16, color: Ide.textFaint),
                      ),
                      if (i == crumbs.length - 1) ...[FileIcon(crumbs[i], size: 14), const SizedBox(width: 5)],
                      Text(
                        crumbs[i],
                        style: TextStyle(fontSize: 13.5, color: i == crumbs.length - 1 ? Ide.text : Ide.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (editing case final e?)
            CodeEditorTapRegion(
              child: SafeListenableBuilder(
                listenable: e,
                builder: (context) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: tr('Undo (Ctrl+Z)', 'Annuler (Ctrl+Z)'),
                      visualDensity: VisualDensity.compact,
                      onPressed: e.canUndo ? e.undo : null,
                      icon: const Icon(Icons.undo_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: tr('Redo (Ctrl+Y)', 'Rétablir (Ctrl+Y)'),
                      visualDensity: VisualDensity.compact,
                      onPressed: e.canRedo ? e.redo : null,
                      icon: const Icon(Icons.redo_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          _RunButton(onTap: onRun, compact: MediaQuery.sizeOf(context).width < 420),
          IconButton(
            tooltip: tr('Command palette', 'Palette de commandes'),
            onPressed: onPalette,
            icon: const Icon(Icons.keyboard_command_key_rounded, size: 20),
          ),
          menu,
        ],
      ),
    );
  }
}

class _RunButton extends StatelessWidget {
  final VoidCallback onTap;
  final bool compact; // icon only on phones, room for undo/redo
  const _RunButton({required this.onTap, this.compact = false});
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tr('Run / deploy (F5)', 'Exécuter / déployer (F5)'),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: 6),
        decoration: BoxDecoration(color: Ide.success.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.play_arrow_rounded, size: 20, color: Ide.success),
            if (!compact) ...[
              const SizedBox(width: 2),
              const Text(
                'Run',
                style: TextStyle(color: Ide.success, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Editor tabs with file-type marks; ● for unsaved, × to close.
class EditorTabStrip extends StatelessWidget {
  final List<OpenDoc> docs;
  final int current;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onClose;
  final ValueChanged<int> onMenu;

  const EditorTabStrip({
    super.key,
    required this.docs,
    required this.current,
    required this.onSelect,
    required this.onClose,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: Ide.tabBar,
      decoration: const BoxDecoration(
        color: Ide.panel,
        border: Border(bottom: BorderSide(color: Ide.border)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: docs.length,
        itemBuilder: (_, i) {
          final d = docs[i];
          final sel = i == current;
          return ValueListenableBuilder(
            valueListenable: d.diagnostics,
            builder: (context, diags, _) {
              final hasError = diags.any((x) => x.severity == DiagnosticSeverity.error);
              return InkWell(
                onTap: () => onSelect(i),
                onLongPress: () => onMenu(i),
                child: Container(
                  padding: const EdgeInsets.only(left: 12, right: 2),
                  decoration: BoxDecoration(
                    color: sel ? Ide.editor : null,
                    border: Border(
                      top: BorderSide(color: sel ? Ide.accent : Colors.transparent, width: 2),
                      right: const BorderSide(color: Ide.border),
                    ),
                  ),
                  child: Row(
                    children: [
                      FileIcon(d.name, size: 15),
                      const SizedBox(width: 7),
                      Text(
                        d.name,
                        style: TextStyle(
                          fontSize: 13,
                          color: hasError ? Ide.error : (sel ? Ide.text : Ide.textMuted),
                          decoration: hasError ? TextDecoration.underline : null,
                          decorationColor: Ide.error,
                          decorationStyle: TextDecorationStyle.wavy,
                        ),
                      ),
                      SizedBox(
                        width: 34,
                        height: Ide.tabBar,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: d.dirty ? tr('Unsaved — close', 'Non enregistré — fermer') : tr('Close', 'Fermer'),
                          onPressed: () => onClose(i),
                          icon: d.dirty
                              ? const Icon(Icons.circle, size: 9, color: Ide.text)
                              : Icon(Icons.close_rounded, size: 15, color: sel ? Ide.textMuted : Ide.textFaint),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class StatusInfo {
  final String location; // "local" / "user@host"
  final bool remote;
  final String? branch;
  final int errors;
  final int warnings;
  final int? line;
  final int? col;
  final String? indent;
  final String? eol;
  final String? language;
  final LspState? lsp;

  const StatusInfo({
    required this.location,
    required this.remote,
    this.branch,
    this.errors = 0,
    this.warnings = 0,
    this.line,
    this.col,
    this.indent,
    this.eol,
    this.language,
    this.lsp,
  });
}

/// Bottom status bar (VS Code / JetBrains): context on the left, cursor and
/// file facts on the right. Every item is a tap target.
class StatusBar extends StatelessWidget {
  final StatusInfo info;
  final VoidCallback onLocation;
  final VoidCallback onBranch;
  final VoidCallback onProblems;
  final VoidCallback onCursor;
  final VoidCallback onLsp;

  const StatusBar({
    super.key,
    required this.info,
    required this.onLocation,
    required this.onBranch,
    required this.onProblems,
    required this.onCursor,
    required this.onLsp,
  });

  @override
  Widget build(BuildContext context) {
    Widget item(Widget child, VoidCallback? onTap, {Color? bg}) => InkWell(
      onTap: onTap,
      child: Container(
        color: bg,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        child: child,
      ),
    );
    const style = TextStyle(fontSize: 11.5, color: Ide.textMuted);
    final lspColor = switch (info.lsp) {
      LspState.ready => Ide.success,
      LspState.failed => Ide.error,
      LspState.starting => Ide.warning,
      _ => Ide.textFaint,
    };
    return Container(
      height: Ide.statusBar,
      decoration: const BoxDecoration(
        color: Ide.panel,
        border: Border(top: BorderSide(color: Ide.border)),
      ),
      child: Row(
        children: [
          item(
            Row(
              children: [
                Icon(info.remote ? Icons.cloud_rounded : Icons.phone_android_rounded, size: 13, color: Colors.white),
                const SizedBox(width: 4),
                Text(info.location, style: const TextStyle(fontSize: 11.5, color: Colors.white)),
              ],
            ),
            onLocation,
            bg: info.remote ? Ide.accent : const Color(0xFF3D4047),
          ),
          if (info.branch != null)
            item(
              Row(
                children: [
                  const Icon(Icons.call_split_rounded, size: 13, color: Ide.textMuted),
                  const SizedBox(width: 3),
                  Text(info.branch!, style: style),
                ],
              ),
              onBranch,
            ),
          item(
            Row(
              children: [
                Icon(Icons.cancel_outlined, size: 13, color: info.errors > 0 ? Ide.error : Ide.textFaint),
                Text(' ${info.errors}  ', style: style),
                Icon(Icons.warning_amber_rounded, size: 13, color: info.warnings > 0 ? Ide.warning : Ide.textFaint),
                Text(' ${info.warnings}', style: style),
              ],
            ),
            onProblems,
          ),
          const Spacer(),
          if (info.line != null) item(Text('Ln ${info.line}, Col ${info.col}', style: style), onCursor),
          if (info.indent != null)
            LayoutBuilder(
              builder: (context, _) {
                // Secondary facts only when there is room.
                final wide = MediaQuery.sizeOf(context).width > 520;
                return wide
                    ? Row(
                        children: [
                          item(Text(info.indent!, style: style), null),
                          item(Text(info.eol ?? 'LF', style: style), null),
                          item(const Text('UTF-8', style: style), null),
                        ],
                      )
                    : const SizedBox.shrink();
              },
            ),
          if (info.language != null)
            item(
              Row(
                children: [
                  if (info.lsp != null) ...[Icon(Icons.circle, size: 7, color: lspColor), const SizedBox(width: 5)],
                  Text(info.language!, style: style),
                ],
              ),
              onLsp,
            ),
        ],
      ),
    );
  }
}
