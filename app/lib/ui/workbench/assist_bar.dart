import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import '../../lsp/lsp_client.dart';
import '../theme/ide_theme.dart';
import '../widgets/safe_listenable_builder.dart';
import 'open_doc.dart';
import '../../l10n.dart';

/// Most severe diagnostic on the cursor's line (the one the developer is
/// looking at), or null.
Diagnostic? diagnosticAtLine(List<Diagnostic> all, int line) {
  Diagnostic? best;
  for (final d in all) {
    if (line < d.range.start.line || line > d.range.end.line) continue;
    if (best == null || d.severity.index < best.severity.index) best = d;
  }
  return best;
}

/// Contextual strip above the keyboard: parameter hints while typing a call,
/// otherwise the problem on the current line with a one-tap fix.
class AssistBar extends StatelessWidget {
  final OpenDoc doc;
  final void Function(Diagnostic d) onFix;
  const AssistBar({super.key, required this.doc, required this.onFix});

  @override
  Widget build(BuildContext context) {
    return SafeListenableBuilder(
      listenable: Listenable.merge([doc.controller, doc.diagnostics, doc.signature]),
      builder: (context) {
        final sig = doc.signature.value;
        if (sig != null) return _frame(_signature(sig));
        final sel = doc.controller.selection;
        if (!sel.isCollapsed) return const SizedBox.shrink();
        final d = diagnosticAtLine(doc.diagnostics.value, sel.extentIndex);
        if (d == null) return const SizedBox.shrink();
        return _frame(_diagnostic(d));
      },
    );
  }

  Widget _frame(Widget child) => CodeEditorTapRegion(
    child: Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: Ide.panel.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Ide.border),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: child,
    ),
  );

  Widget _signature(SignatureHelp s) {
    final style = Ide.code(size: 12.5, color: Ide.textMuted);
    final spans = <TextSpan>[];
    final a = s.activeStart, b = s.activeEnd;
    if (a != null && b != null && a >= 0 && b <= s.label.length && a < b) {
      spans
        ..add(TextSpan(text: s.label.substring(0, a)))
        ..add(
          TextSpan(
            text: s.label.substring(a, b),
            style: const TextStyle(color: Ide.accent, fontWeight: FontWeight.w700, decoration: TextDecoration.underline),
          ),
        )
        ..add(TextSpan(text: s.label.substring(b)));
    } else {
      spans.add(TextSpan(text: s.label));
    }
    final docLine = s.documentation?.trim().split('\n').first;
    return Row(
      children: [
        const Icon(Icons.functions_rounded, size: 16, color: Ide.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text.rich(TextSpan(style: style, children: spans), maxLines: 2, overflow: TextOverflow.ellipsis),
              if (docLine != null && docLine.isNotEmpty)
                Text(
                  docLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                ),
            ],
          ),
        ),
        if (s.count > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text('${s.index + 1}/${s.count}', style: const TextStyle(fontSize: 11, color: Ide.textFaint)),
          ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tr('Hide', 'Masquer'),
          onPressed: () => doc.signature.value = null,
          icon: const Icon(Icons.close_rounded, size: 16),
        ),
      ],
    );
  }

  Widget _diagnostic(Diagnostic d) {
    final (icon, color) = switch (d.severity) {
      DiagnosticSeverity.error => (Icons.error_rounded, Ide.error),
      DiagnosticSeverity.warning => (Icons.warning_amber_rounded, Ide.warning),
      _ => (Icons.info_outline_rounded, Ide.info),
    };
    final canFix = doc.lsp?.supportsCodeActions ?? false;
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            d.source == null ? d.message : '${d.message}  · ${d.source}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, height: 1.3),
          ),
        ),
        if (canFix)
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: Ide.warning),
            onPressed: () => onFix(d),
            icon: const Icon(Icons.lightbulb_rounded, size: 16),
            label: Text(tr('Fix', 'Corriger')),
          ),
      ],
    );
  }
}
