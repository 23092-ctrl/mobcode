import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import 'workbench/edit_ops.dart';

import 'theme/ide_theme.dart';
import '../l10n.dart';

/// In-file find / replace bar (re_editor `findBuilder`).
class FindPanel extends StatelessWidget implements PreferredSizeWidget {
  final CodeFindController controller;
  final bool readOnly;

  const FindPanel({super.key, required this.controller, required this.readOnly});

  @override
  Size get preferredSize => Size.fromHeight(controller.value == null ? 0 : (controller.value!.replaceMode ? 92 : 48));

  @override
  Widget build(BuildContext context) {
    final value = controller.value;
    if (value == null) return const SizedBox.shrink();
    final result = value.result;
    final count = result == null ? '' : '${result.index + 1}/${result.matches.length}';
    Widget toggle(String label, bool on, VoidCallback onTap) => InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: on ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.3) : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
      ),
    );
    return Material(
      color: Ide.panel,
      shape: const Border(bottom: BorderSide(color: Ide.border)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: readOnly ? null : controller.toggleMode,
                    icon: Icon(value.replaceMode ? Icons.expand_less : Icons.expand_more),
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller.findInputController,
                      focusNode: controller.findInputFocusNode,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: tr('Search', 'Rechercher'),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  Text(count, style: const TextStyle(fontSize: 12)),
                  const SizedBox(width: 4),
                  toggle('Aa', value.option.caseSensitive, controller.toggleCaseSensitive),
                  toggle('.*', value.option.regex, controller.toggleRegex),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: result == null ? null : controller.previousMatch,
                    icon: const Icon(Icons.arrow_upward, size: 18),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: result == null ? null : controller.nextMatch,
                    icon: const Icon(Icons.arrow_downward, size: 18),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: controller.close,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            if (value.replaceMode)
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    const SizedBox(width: 40),
                    Expanded(
                      child: TextField(
                        controller: controller.replaceInputController,
                        focusNode: controller.replaceInputFocusNode,
                        style: const TextStyle(fontSize: 14),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: tr('Replace', 'Remplacer'),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: result == null ? null : controller.replaceMatch,
                      child: Text(tr('Replace', 'Remplacer')),
                    ),
                    TextButton(
                      onPressed: result == null ? null : controller.replaceAllMatches,
                      child: Text(tr('All', 'Tout')),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Symbol / navigation row above the soft keyboard: what phone keyboards
/// make painful for code (brackets, tab, arrows, undo).
class CodeKeysBar extends StatelessWidget {
  final CodeLineEditingController controller;

  /// Line comment token of the language (`//`, `#`…), null if none.
  final String? lineComment;

  /// Shows the Emmet key (HTML-like files).
  final bool emmet;
  const CodeKeysBar({super.key, required this.controller, this.lineComment, this.emmet = false});

  @override
  Widget build(BuildContext context) {
    Widget key(String label, VoidCallback onTap, {IconData? icon}) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(minWidth: 42),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        child: icon != null
            ? Icon(icon, size: 19, color: Ide.textMuted)
            : Text(label, style: Ide.code(size: 15, color: Ide.text)),
      ),
    );
    void ins(String s) => controller.replaceSelection(s);
    void pair(String open, String close) {
      final sel = controller.selectedText;
      controller.replaceSelection('$open$sel$close');
      if (sel.isEmpty) controller.moveCursor(AxisDirection.left);
    }

    // Same tap group as the editor: keys must not unfocus it (that dropped
    // the selection, so copy/cut after "select all" did nothing).
    return CodeEditorTapRegion(
      child: Container(
        height: 44,
        decoration: const BoxDecoration(
          color: Ide.panel,
          border: Border(top: BorderSide(color: Ide.border)),
        ),
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            key('', controller.undo, icon: Icons.undo_rounded),
            key('', controller.redo, icon: Icons.redo_rounded),
            if (emmet) key('', () => expandEmmetAtCursor(controller), icon: Icons.bolt_rounded),
            if (lineComment case final t?) key(t, () => toggleCommentAtSelection(controller, t)),
            key('', () => duplicateSelectedLines(controller), icon: Icons.control_point_duplicate_rounded),
            key('', controller.moveSelectionLinesUp, icon: Icons.move_up_rounded),
            key('', controller.moveSelectionLinesDown, icon: Icons.move_down_rounded),
            Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 2), color: Ide.divider),
            key('', controller.selectAll, icon: Icons.select_all_rounded),
            key('', () {
              controller.copy();
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(duration: Duration(milliseconds: 1200), content: Text(tr('Copied', 'Copié'))));
            }, icon: Icons.content_copy_rounded),
            key('', controller.cut, icon: Icons.content_cut_rounded),
            key('', controller.paste, icon: Icons.content_paste_rounded),
            Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 2), color: Ide.divider),
            key('⇥', controller.applyIndent),
            key('⇤', controller.applyOutdent),
            key('', () => controller.moveCursor(AxisDirection.left), icon: Icons.chevron_left),
            key('', () => controller.moveCursor(AxisDirection.right), icon: Icons.chevron_right),
            key('', () => controller.moveCursor(AxisDirection.up), icon: Icons.keyboard_arrow_up),
            key('', () => controller.moveCursor(AxisDirection.down), icon: Icons.keyboard_arrow_down),
            key('{}', () => pair('{', '}')),
            key('()', () => pair('(', ')')),
            key('[]', () => pair('[', ']')),
            key('""', () => pair('"', '"')),
            key("''", () => pair("'", "'")),
            key('<>', () => pair('<', '>')),
            for (final s in [
              ';',
              ':',
              '=',
              '.',
              ',',
              '_',
              '-',
              '+',
              '*',
              '/',
              '\\',
              '&',
              '|',
              '!',
              '?',
              '#',
              '\$',
              '%',
              '`',
              '@',
            ])
              key(s, () => ins(s)),
          ],
        ),
      ),
    );
  }
}

/// Compact floating bar shown while a selection exists.
class SelectionActionBar extends StatelessWidget {
  final CodeLineEditingController controller;
  const SelectionActionBar({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    void done(String msg) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(duration: const Duration(milliseconds: 1200), content: Text(msg)));
    Widget action(IconData icon, String label, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: Ide.text),
            const SizedBox(width: 5),
            Text(label, style: const TextStyle(fontSize: 13, color: Ide.text)),
          ],
        ),
      ),
    );
    final lines = controller.selection.endIndex - controller.selection.startIndex + 1;
    // Part of the editor's tap group: tapping here must not unfocus the
    // editor (which would drop the selection before Copy runs).
    return CodeEditorTapRegion(
      child: Material(
        color: Ide.panelHigh,
        elevation: 6,
        shadowColor: Colors.black,
        borderRadius: BorderRadius.circular(10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            action(Icons.content_copy_rounded, tr('Copy', 'Copier'), () async {
              await controller.copy();
              done(lines > 1 ? tr('$lines lines copied', '$lines lignes copiées') : tr('Copied', 'Copié'));
            }),
            action(Icons.content_cut_rounded, tr('Cut', 'Couper'), () {
              controller.cut();
              done(tr('Cut', 'Coupé'));
            }),
            action(Icons.content_paste_rounded, tr('Paste', 'Coller'), controller.paste),
            if (!controller.isAllSelected) action(Icons.select_all_rounded, tr('All', 'Tout'), controller.selectAll),
            IconButton(
              tooltip: tr('Deselect', 'Désélectionner'),
              visualDensity: VisualDensity.compact,
              onPressed: controller.cancelSelection,
              icon: const Icon(Icons.close_rounded, size: 17, color: Ide.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
