import 'package:flutter/material.dart';

import '../../workspace/local_history.dart';
import '../theme/ide_theme.dart';
import '../../l10n.dart';

String relativeTime(DateTime t, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inSeconds < 60) return tr('just now', 'à l\'instant');
  if (d.inMinutes < 60) return tr('${d.inMinutes} min ago', 'il y a ${d.inMinutes} min');
  if (d.inHours < 24) return tr('${d.inHours} h ago', 'il y a ${d.inHours} h');
  if (d.inDays < 7) return tr('${d.inDays} d ago', 'il y a ${d.inDays} j');
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
}

/// Versions of one file kept by MobCode, newest first.
class LocalHistoryScreen extends StatefulWidget {
  final String name;
  final String relPath;
  final LocalHistory history;
  final Future<String> Function() current;
  final Future<void> Function(String text) onRestore;
  const LocalHistoryScreen({
    super.key,
    required this.name,
    required this.relPath,
    required this.history,
    required this.current,
    required this.onRestore,
  });

  @override
  State<LocalHistoryScreen> createState() => _LocalHistoryScreenState();
}

class _LocalHistoryScreenState extends State<LocalHistoryScreen> {
  List<HistoryEntry>? versions;

  @override
  void initState() {
    super.initState();
    widget.history.list(widget.relPath).then((v) => mounted ? setState(() => versions = v) : null);
  }

  @override
  Widget build(BuildContext context) {
    final v = versions;
    return Scaffold(
      appBar: AppBar(title: Text('Historique local · ${widget.name}')),
      body: v == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : v.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  tr('No saved versions.\nMobCode keeps a version every time you save.', 'Aucune version enregistrée.\nMobCode garde une version à chaque enregistrement.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Ide.textMuted),
                ),
              ),
            )
          : ListView.separated(
              itemCount: v.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: Ide.divider),
              itemBuilder: (_, i) => ListTile(
                leading: const Icon(Icons.history_rounded, color: Ide.textMuted),
                title: Text(relativeTime(v[i].time)),
                subtitle: Text(
                  i == 0 ? tr('Most recent version', 'Version la plus récente') : '${v.length - i}ᵉ version',
                  style: const TextStyle(fontSize: 12, color: Ide.textFaint),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final old = await v[i].file.readAsString();
                  final cur = await widget.current();
                  if (!context.mounted) return;
                  final restored = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => _VersionScreen(
                        title: relativeTime(v[i].time),
                        diff: lineDiff(cur, old),
                        onRestore: () => widget.onRestore(old),
                      ),
                    ),
                  );
                  if (restored == true && context.mounted) Navigator.pop(context);
                },
              ),
            ),
    );
  }
}

/// What restoring a version would change (current → version).
class _VersionScreen extends StatelessWidget {
  final String title;
  final List<DiffLine> diff;
  final Future<void> Function() onRestore;
  const _VersionScreen({required this.title, required this.diff, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    final added = diff.where((d) => d.$1 == '+').length;
    final removed = diff.where((d) => d.$1 == '-').length;
    // Changed lines with 3 lines of context, like a unified diff.
    final keep = List.filled(diff.length, false);
    for (var i = 0; i < diff.length; i++) {
      if (diff[i].$1 != ' ') {
        for (var k = i - 3; k <= i + 3; k++) {
          if (k >= 0 && k < diff.length) keep[k] = true;
        }
      }
    }
    final rows = <Widget>[];
    for (var i = 0; i < diff.length; i++) {
      if (!keep[i]) {
        if (i == 0 || keep[i - 1]) {
          rows.add(Container(height: 18, color: const Color(0x1A3574F0), alignment: Alignment.center, child: Text('⋯', style: Ide.code(size: 11, color: Ide.info))));
        }
        continue;
      }
      final (k, line) = diff[i];
      rows.add(
        Container(
          color: k == '+' ? const Color(0x2A5FB865) : (k == '-' ? const Color(0x2AF75464) : null),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
          child: Text(
            '$k ${line.isEmpty ? ' ' : line}',
            softWrap: false,
            style: Ide.code(
              size: 12,
              color: k == '+' ? const Color(0xFFB5E3B8) : (k == '-' ? const Color(0xFFF5B5BC) : Ide.textMuted),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          Center(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '+$added ', style: const TextStyle(color: Ide.added)),
                  TextSpan(text: '−$removed', style: const TextStyle(color: Ide.error)),
                ],
              ),
              style: Ide.code(size: 12.5),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await onRestore();
          if (context.mounted) Navigator.pop(context, true);
        },
        icon: const Icon(Icons.restore_rounded),
        label: Text(tr('Restore this version', 'Restaurer cette version')),
      ),
      body: added + removed == 0
          ? Center(child: Text(tr('Same as the current file', 'Identique au fichier actuel'), style: TextStyle(color: Ide.textMuted)))
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 90),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
                ),
              ),
            ),
    );
  }
}
