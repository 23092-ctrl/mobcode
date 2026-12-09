import 'package:flutter/material.dart';

import '../../workspace/project_fs.dart';
import '../theme/ide_theme.dart';
import 'diff_view.dart';
import '../../l10n.dart';

String gitQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

/// One commit of `git log`.
class GitCommit {
  final String sha, author, when, subject, refs;
  const GitCommit(this.sha, this.author, this.when, this.subject, this.refs);
}

const _sep = '\x1f';

/// `git log` in a parse-proof format (unit separator between fields).
String gitLogCommand({int max = 300, String? path}) =>
    "git log -n $max --date=relative --pretty=format:'%h$_sep%an$_sep%ad$_sep%s$_sep%D'"
    '${path == null ? '' : ' -- ${gitQuote(path)}'}';

List<GitCommit> parseGitLog(String out) => [
  for (final l in out.split('\n'))
    if (l.split(_sep) case [final sha, final a, final w, final s, final refs]) GitCommit(sha, a, w, s, refs),
];

/// Local branches: (name, isCurrent), current first.
List<(String, bool)> parseBranches(String out) {
  final list = [
    for (final l in out.split('\n'))
      if (l.trim().isNotEmpty && !l.contains('HEAD detached')) (l.substring(2).trim(), l.startsWith('*')),
  ];
  list.sort((a, b) => a.$2 == b.$2 ? a.$1.compareTo(b.$1) : (a.$2 ? -1 : 1));
  return list;
}

/// Commit history of the project (or of one file), each commit opening its diff.
class GitHistoryScreen extends StatefulWidget {
  final ProjectFs fs;
  final String? path;
  const GitHistoryScreen({super.key, required this.fs, this.path});

  @override
  State<GitHistoryScreen> createState() => _GitHistoryScreenState();
}

class _GitHistoryScreenState extends State<GitHistoryScreen> {
  List<GitCommit>? commits;
  String? error;

  @override
  void initState() {
    super.initState();
    widget.fs.exec('${gitLogCommand(path: widget.path)} 2>&1').then((r) {
      if (!mounted) return;
      setState(() {
        if (r.ok) {
          commits = parseGitLog(r.out);
        } else {
          error = r.out.trim();
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = commits;
    return Scaffold(
      appBar: AppBar(title: Text(widget.path == null ? 'Historique' : 'Historique · ${widget.path!.split('/').last}')),
      body: c == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Text(error!, style: const TextStyle(color: Ide.textMuted)),
            )
          : c.isEmpty
          ? Center(child: Text(tr('No commits', 'Aucun commit'), style: TextStyle(color: Ide.textMuted)))
          : ListView.separated(
              itemCount: c.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: Ide.divider),
              itemBuilder: (_, i) {
                final x = c[i];
                return ListTile(
                  dense: true,
                  title: Text(x.subject, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                  subtitle: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: x.sha, style: Ide.code(size: 11.5, color: Ide.warning)),
                        TextSpan(text: '  ${x.author} · ${x.when}'),
                        if (x.refs.isNotEmpty)
                          TextSpan(text: '  ${x.refs}', style: const TextStyle(color: Ide.accent)),
                      ],
                    ),
                    style: const TextStyle(fontSize: 12, color: Ide.textFaint),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DiffScreen.command(
                        fs: widget.fs,
                        title: x.subject,
                        subtitle: '${x.sha} · ${x.author} · ${x.when}',
                        command:
                            'git show --no-color --stat --patch ${x.sha}'
                            '${widget.path == null ? '' : ' -- ${gitQuote(widget.path!)}'}',
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Branch picker: switch, create (from the current one), delete merged.
Future<void> showBranchSheet(BuildContext context, ProjectFs fs, {required VoidCallback onChanged}) async {
  final r = await fs.exec('git branch --no-color 2>&1');
  if (!context.mounted) return;
  final branches = parseBranches(r.out);
  final messenger = ScaffoldMessenger.of(context);
  Future<void> run(String cmd, String ok) async {
    final res = await fs.exec('$cmd 2>&1');
    messenger.showSnackBar(SnackBar(content: Text(res.ok ? ok : res.out.trim().split('\n').take(4).join('\n'))));
    onChanged();
  }

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add_rounded, color: Ide.accent),
              title: Text(tr('New branch…', 'Nouvelle branche…')),
              onTap: () async {
                Navigator.pop(ctx);
                final c = TextEditingController();
                final name = await showDialog<String>(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: Text(tr('New branch', 'Nouvelle branche')),
                    content: TextField(
                      controller: c,
                      autofocus: true,
                      decoration: InputDecoration(hintText: tr('feature/my-feature', 'feature/ma-fonctionnalite')),
                      onSubmitted: (v) => Navigator.pop(d, v),
                    ),
                    actions: [FilledButton(onPressed: () => Navigator.pop(d, c.text), child: Text(tr('Create', 'Créer')))],
                  ),
                );
                final n = name?.trim() ?? '';
                if (n.isNotEmpty) await run('git switch -c ${gitQuote(n)}', tr('Branch “$n” created', 'Branche « $n » créée'));
              },
            ),
            const Divider(height: 1),
            for (final (name, current) in branches)
              ListTile(
                dense: true,
                leading: Icon(
                  current ? Icons.radio_button_checked_rounded : Icons.call_split_rounded,
                  color: current ? Ide.success : Ide.textMuted,
                  size: 20,
                ),
                title: Text(name, style: TextStyle(fontWeight: current ? FontWeight.w600 : null)),
                trailing: current
                    ? null
                    : PopupMenuButton<String>(
                        onSelected: (v) async {
                          Navigator.pop(ctx);
                          if (v == 'merge') await run('git merge --no-edit ${gitQuote(name)}', tr('“$name” merged', '« $name » fusionnée'));
                          if (v == 'delete') await run('git branch -d ${gitQuote(name)}', tr('“$name” deleted', '« $name » supprimée'));
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'merge', child: Text(tr('Merge into current branch', 'Fusionner dans la branche courante'))),
                          PopupMenuItem(value: 'delete', child: Text(tr('Delete (if merged)', 'Supprimer (si fusionnée)'))),
                        ],
                      ),
                onTap: current
                    ? null
                    : () async {
                        Navigator.pop(ctx);
                        await run('git switch ${gitQuote(name)}', tr('On “$name”', 'Sur « $name »'));
                      },
              ),
          ],
        ),
      ),
    ),
  );
}
