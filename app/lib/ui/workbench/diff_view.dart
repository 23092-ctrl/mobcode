import 'package:flutter/material.dart';

import '../../workspace/project_fs.dart';
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import '../../l10n.dart';

/// Unified diff of one file against HEAD (`git diff`), colored like a
/// desktop IDE. Untracked files are shown as entirely added.
class DiffScreen extends StatefulWidget {
  final ProjectFs fs;
  final String relPath;
  final bool untracked;
  final VoidCallback? onOpen;

  /// Shows the output of this git command instead (e.g. `git show <sha>`).
  final String? command;
  final String? subtitle;
  const DiffScreen({
    super.key,
    required this.fs,
    required this.relPath,
    required this.untracked,
    required this.onOpen,
    this.command,
    this.subtitle,
  });

  /// A commit, a stash entry… : any command printing a patch.
  const DiffScreen.command({super.key, required this.fs, required String title, required String this.command, this.subtitle})
    : relPath = title,
      untracked = false,
      onOpen = null;

  @override
  State<DiffScreen> createState() => _DiffScreenState();
}

class _DiffScreenState extends State<DiffScreen> {
  List<String>? lines;
  String? error;

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final path = _q(widget.relPath);
    final cmd = widget.command != null
        ? '${widget.command!} 2>&1'
        : widget.untracked
        ? 'git diff --no-color --no-index -- /dev/null $path; true'
        : 'git diff --no-color HEAD -- $path 2>/dev/null || git diff --no-color --cached -- $path';
    final r = await widget.fs.exec(cmd);
    if (!mounted) return;
    setState(() {
      if (r.out.trim().isEmpty) {
        error = r.ok ? tr('No differences', 'Aucune différence') : r.out.trim();
      } else {
        lines = r.out.split('\n');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = lines;
    final added = l?.where((x) => x.startsWith('+') && !x.startsWith('+++')).length ?? 0;
    final removed = l?.where((x) => x.startsWith('-') && !x.startsWith('---')).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            if (widget.command == null) ...[
              FileIcon(widget.relPath.split('/').last, size: 18),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.relPath, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                  if (widget.subtitle != null)
                    Text(
                      widget.subtitle!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (l != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Center(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '+$added ',
                        style: const TextStyle(color: Ide.added),
                      ),
                      TextSpan(
                        text: '−$removed',
                        style: const TextStyle(color: Ide.error),
                      ),
                    ],
                  ),
                  style: Ide.code(size: 12.5),
                ),
              ),
            ),
          if (widget.onOpen case final open?)
            IconButton(
              tooltip: tr('Open file', 'Ouvrir le fichier'),
              onPressed: () {
                Navigator.pop(context);
                open();
              },
              icon: const Icon(Icons.edit_note_rounded),
            ),
        ],
      ),
      body: l == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Text(error!, style: const TextStyle(color: Ide.textMuted)),
            )
          : ListView.builder(
              itemCount: l.length,
              itemBuilder: (_, i) {
                final line = l[i];
                final (bg, fg) = switch (line) {
                  _ when line.startsWith('+++') || line.startsWith('---') => (null, Ide.textFaint),
                  _ when line.startsWith('+') => (const Color(0x2A5FB865), const Color(0xFFB5E3B8)),
                  _ when line.startsWith('-') => (const Color(0x2AF75464), const Color(0xFFF5B5BC)),
                  _ when line.startsWith('@@') => (const Color(0x1A3574F0), Ide.info),
                  _ when line.startsWith('commit ') => (const Color(0x1AF2C55C), const Color(0xFFF2C55C)),
                  _ when line.startsWith('diff ') || line.startsWith('index ') || line.startsWith('new file') => (
                    null,
                    Ide.textFaint,
                  ),
                  _ => (null, Ide.textMuted),
                };
                return Container(
                  color: bg,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
                  child: Text(line.isEmpty ? ' ' : line, style: Ide.code(size: 12, color: fg), softWrap: false),
                );
              },
            ),
    );
  }
}
