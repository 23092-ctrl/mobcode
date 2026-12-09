import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_services.dart';
import '../../core/native_core.dart';
import '../../plugins/plugin.dart';
import '../../run/task_launcher.dart';
import '../../workspace/project_fs.dart';
import '../file_tree.dart';
import '../plugins_screen.dart';
import '../widgets/ide_widgets.dart';
import '../../linuxenv/linux_env.dart';
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import 'diff_view.dart';
import 'git_tools.dart';
import '../../workspace/replace.dart';
import '../../l10n.dart';

enum SideView { explorer, search, git, run, debug, tests, extensions }

extension on SideView {
  (IconData, String) get meta => switch (this) {
    SideView.explorer => (Icons.folder_copy_outlined, tr('Explorer', 'Explorateur')),
    SideView.search => (Icons.search_rounded, tr('Search', 'Rechercher')),
    SideView.git => (Icons.call_split_rounded, tr('Source control', 'Contrôle de source')),
    SideView.run => (Icons.play_circle_outline_rounded, tr('Run & deploy', 'Exécuter & déployer')),
    SideView.debug => (Icons.bug_report_outlined, tr('Debug', 'Débogage')),
    SideView.tests => (Icons.science_outlined, 'Tests'),
    SideView.extensions => (Icons.extension_outlined, 'Extensions'),
  };
}

/// Activity bar + the selected view. Lives in a drawer on phones and as a
/// fixed column on tablets / landscape.
class SidePanel extends StatelessWidget {
  final SideView view;
  final ValueChanged<SideView> onView;
  final VoidCallback onSettings;
  final Widget child;
  final int gitChanges;

  const SidePanel({
    super.key,
    required this.view,
    required this.onView,
    required this.onSettings,
    required this.child,
    this.gitChanges = 0,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Ide.panel,
      child: Row(
        children: [
          Container(
            width: Ide.activityBar,
            decoration: const BoxDecoration(
              color: Ide.activity,
              border: Border(right: BorderSide(color: Ide.border)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 6),
                for (final v in SideView.values)
                  _ActivityButton(
                    icon: v.meta.$1,
                    tooltip: v.meta.$2,
                    selected: v == view,
                    badge: v == SideView.git && gitChanges > 0 ? '$gitChanges' : null,
                    onTap: () => onView(v),
                  ),
                const Spacer(),
                _ActivityButton(
                  icon: Icons.settings_outlined,
                  tooltip: tr('Settings', 'Paramètres'),
                  selected: false,
                  onTap: onSettings,
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _ActivityButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final String? badge;
  final VoidCallback onTap;
  const _ActivityButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: selected ? Ide.accent : Colors.transparent, width: 2)),
        ),
        alignment: Alignment.center,
        child: Badge(
          isLabelVisible: badge != null,
          label: Text(badge ?? ''),
          backgroundColor: Ide.accent,
          child: Icon(icon, size: 24, color: selected ? Ide.text : Ide.textFaint),
        ),
      ),
    ),
  );
}

/// Section header used by every view ("EXPLORATEUR" + actions).
class ViewHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const ViewHeader(this.title, {super.key, this.actions = const []});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: Row(
      children: [
        const SizedBox(width: 14),
        Expanded(
          child: Text(title.toUpperCase(), style: Ide.label, overflow: TextOverflow.ellipsis),
        ),
        ...actions.map(
          (a) => IconTheme(
            data: const IconThemeData(size: 18, color: Ide.textMuted),
            child: a,
          ),
        ),
        const SizedBox(width: 4),
      ],
    ),
  );
}

// ---------------------------------------------------------------- explorer

class ExplorerView extends StatelessWidget {
  final String projectName;
  final ProjectFs fs;
  final GlobalKey<FileTreeState> treeKey;
  final String? selectedPath;
  final void Function(String path) onOpen;
  final void Function(String path)? onInstallApk;
  final void Function(String path)? onHistory;

  const ExplorerView({
    super.key,
    this.onInstallApk,
    this.onHistory,
    required this.projectName,
    required this.fs,
    required this.treeKey,
    required this.selectedPath,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ViewHeader(
        projectName,
        actions: [
          IconButton(
            tooltip: tr('New file', 'Nouveau fichier'),
            onPressed: () => treeKey.currentState?.createIn(fs.root, folder: false),
            icon: const Icon(Icons.note_add_outlined),
          ),
          IconButton(
            tooltip: tr('New folder', 'Nouveau dossier'),
            onPressed: () => treeKey.currentState?.createIn(fs.root, folder: true),
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
          IconButton(
            tooltip: tr('Import files from the phone', 'Importer des fichiers du téléphone'),
            onPressed: () => treeKey.currentState?.importInto(fs.root),
            icon: const Icon(Icons.file_download_outlined),
          ),
          IconButton(
            tooltip: tr('Refresh', 'Actualiser'),
            onPressed: () => treeKey.currentState?.refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      Expanded(
        child: FileTree(
          onHistory: onHistory == null ? null : (e) => onHistory!(e.path),
          key: treeKey,
          fs: fs,
          selectedPath: selectedPath,
          onOpen: (e) => onOpen(e.path),
          onInstallApk: onInstallApk == null ? null : (e) => onInstallApk!(e.path),
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------- search

class SearchView extends StatefulWidget {
  final ProjectFs fs;
  final void Function(String relPath, int line, int col) onHit;

  /// Rewrites one file (open documents are edited in place, undoable).
  /// Returns the number of replacements made.
  final Future<int> Function(String relPath, (String, int) Function(String text) transform)? onReplace;
  const SearchView({super.key, required this.fs, required this.onHit, this.onReplace});
  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final _q = TextEditingController();
  final _r = TextEditingController();
  bool regex = false, caseSensitive = false, busy = false, showReplace = false;

  (String, int) Function(String) get _transform =>
      (text) => replaceInText(text, _q.text, _r.text, regex: regex, caseSensitive: caseSensitive);

  Future<void> _replace(List<String> files) async {
    final cb = widget.onReplace;
    if (cb == null || _q.text.isEmpty) return;
    final count = results?.hits.where((h) => files.contains(h.path)).length ?? 0;
    if (files.length > 1) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Replace all?', 'Tout remplacer ?')),
          content: Text(
            tr('“${_q.text}” → “${_r.text}”\n$count occurrence${count > 1 ? 's' : ''} in ${files.length} files. Open files can still be undone; the others are kept in local history.', '« ${_q.text} » → « ${_r.text} »\n$count occurrence${count > 1 ? 's' : ''} dans ${files.length} fichiers. '
            'Les fichiers ouverts restent annulables, les autres sont gardés dans l\'historique local.'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Replace', 'Remplacer'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    var total = 0;
    for (final f in files) {
      try {
        total += await cb(f, _transform);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$f : $e')));
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$total remplacement${total > 1 ? 's' : ''}')));
    _run();
  }
  SearchResults? results;
  String? error;
  int _gen = 0;

  Future<void> _run() async {
    if (_q.text.isEmpty) return;
    final gen = ++_gen;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await widget.fs.search(_q.text, regex: regex, caseSensitive: caseSensitive);
      if (gen == _gen && mounted) setState(() => results = r);
    } catch (e) {
      if (gen == _gen && mounted) setState(() => error = '$e');
    } finally {
      if (gen == _gen && mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = results;
    final byFile = <String, List<SearchHit>>{};
    for (final h in r?.hits ?? const <SearchHit>[]) {
      byFile.putIfAbsent(h.path, () => []).add(h);
    }
    Widget toggle(String label, bool on, VoidCallback tap, String tip) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: () {
          tap();
          _run();
        },
        borderRadius: BorderRadius.circular(4),
        child: Container(
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: on ? Ide.accentSoft : null,
            border: Border.all(color: on ? Ide.accent : Colors.transparent),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(label, style: Ide.code(size: 12, color: on ? Ide.text : Ide.textMuted)),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ViewHeader(
          tr('Search', 'Rechercher'),
          actions: [
            if (widget.onReplace != null)
              IconButton(
                tooltip: tr('Replace', 'Remplacer'),
                onPressed: () => setState(() => showReplace = !showReplace),
                icon: Icon(Icons.find_replace_rounded, color: showReplace ? Ide.accent : null),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: TextField(
            controller: _q,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _run(),
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tr('Search', 'Rechercher'),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  toggle(
                    'Aa',
                    caseSensitive,
                    () => setState(() => caseSensitive = !caseSensitive),
                    tr('Match case', 'Respecter la casse'),
                  ),
                  toggle('.*', regex, () => setState(() => regex = !regex), tr('Regular expression', 'Expression régulière')),
                ],
              ),
            ),
          ),
        ),
        if (showReplace)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _r,
                    style: const TextStyle(fontSize: 14),
                    decoration: InputDecoration(hintText: regex ? tr('Replace with (\$1 = group 1)', 'Remplacer par (\$1 = groupe 1)') : tr('Replace with', 'Remplacer par')),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: tr('Replace all', 'Tout remplacer'),
                  onPressed: results == null || results!.hits.isEmpty
                      ? null
                      : () => _replace({for (final h in results!.hits) h.path}.toList()),
                  icon: const Icon(Icons.done_all_rounded, size: 20),
                ),
              ],
            ),
          ),
        if (busy) const LinearProgressIndicator(minHeight: 2),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(error!, style: const TextStyle(color: Ide.error)),
          ),
        if (r != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            child: Text(
              tr('${r.hits.length} result${r.hits.length > 1 ? 's' : ''} in ${byFile.length} file${byFile.length > 1 ? 's' : ''}${r.truncated ? ' — limit reached' : ''}', '${r.hits.length} résultat${r.hits.length > 1 ? 's' : ''} dans ${byFile.length} fichier${byFile.length > 1 ? 's' : ''}'
              '${r.truncated ? ' — limite atteinte' : ''}'),
              style: const TextStyle(fontSize: 12, color: Ide.textFaint),
            ),
          ),
        Expanded(
          child: ListView(
            children: [
              for (final entry in byFile.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Row(
                    children: [
                      FileIcon(entry.key.split('/').last, size: 15),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: entry.key.split('/').last, style: const TextStyle(fontSize: 13)),
                              TextSpan(
                                text:
                                    '  ${entry.key.contains('/') ? entry.key.substring(0, entry.key.lastIndexOf('/')) : ''}',
                                style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                              ),
                            ],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (showReplace)
                        InkWell(
                          onTap: () => _replace([entry.key]),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Tooltip(
                              message: tr('Replace in this file', 'Remplacer dans ce fichier'),
                              child: Icon(Icons.find_replace_rounded, size: 16, color: Ide.accent),
                            ),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(color: Ide.panelHigh, borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          '${entry.value.length}',
                          style: const TextStyle(fontSize: 11, color: Ide.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final h in entry.value)
                  InkWell(
                    onTap: () => widget.onHit(h.path, h.line, h.col),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(34, 5, 12, 5),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 34,
                            child: Text('${h.line + 1}', style: Ide.code(size: 11, color: Ide.textFaint)),
                          ),
                          Expanded(child: _HighlightedLine(h.text, h.col, _q.text.length)),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _HighlightedLine extends StatelessWidget {
  final String text;
  final int col;
  final int len;
  const _HighlightedLine(this.text, this.col, this.len);

  @override
  Widget build(BuildContext context) {
    final t = text.trimLeft();
    final shift = text.length - t.length;
    final start = (col - shift).clamp(0, t.length);
    final end = (start + len).clamp(0, t.length);
    return Text.rich(
      TextSpan(
        style: Ide.code(size: 12, color: Ide.textMuted),
        children: [
          TextSpan(text: t.substring(0, start)),
          TextSpan(
            text: t.substring(start, end),
            style: const TextStyle(color: Ide.text, backgroundColor: Color(0x553574F0)),
          ),
          TextSpan(text: t.substring(end)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

// ---------------------------------------------------------------- git

class GitChange {
  final String code; // porcelain XY
  final String path;
  const GitChange(this.code, this.path);

  /// Has changes in the index (will be part of the next commit).
  bool get staged => code[0] != ' ' && code[0] != '?';

  /// Has changes in the working tree not yet staged (or is untracked).
  bool get unstaged => code == '??' || (code.length > 1 && code[1] != ' ');

  String get letter {
    if (code == '??') return 'U';
    final c = code.replaceAll(' ', '');
    return c.isEmpty ? '?' : c[0];
  }

  Color get color => switch (letter) {
    'M' => Ide.modified,
    'A' || 'U' => Ide.added,
    'D' => Ide.error,
    'R' => Ide.info,
    _ => Ide.textMuted,
  };
}

/// Parses `git status --porcelain=v1 -b` output.
({String? branch, List<GitChange> changes}) parseGitStatus(String out) {
  String? branch;
  final changes = <GitChange>[];
  for (final line in out.split('\n')) {
    if (line.startsWith('## ')) {
      var b = line.substring(3);
      if (b.startsWith('No commits yet on ')) b = b.substring('No commits yet on '.length);
      final dots = b.indexOf('...');
      branch = (dots >= 0 ? b.substring(0, dots) : b.split(' ').first).trim();
    } else if (line.length > 3) {
      var path = line.substring(3);
      final arrow = path.indexOf(' -> ');
      if (arrow >= 0) path = path.substring(arrow + 4);
      if (path.startsWith('"') && path.endsWith('"')) path = path.substring(1, path.length - 1);
      changes.add(GitChange(line.substring(0, 2), path));
    }
  }
  return (branch: branch, changes: changes);
}

class GitView extends StatefulWidget {
  final ProjectFs fs;
  final void Function(String relPath) onOpen;
  final void Function(String command, String label) runInTerminal;
  final void Function(String? branch, int changes) onStatus;
  const GitView({
    super.key,
    required this.fs,
    required this.onOpen,
    required this.runInTerminal,
    required this.onStatus,
  });

  @override
  State<GitView> createState() => GitViewState();
}

class GitViewState extends State<GitView> {
  final _msg = TextEditingController();
  bool loading = true;
  String? unavailable;
  bool notRepo = false;
  String? branch;
  List<GitChange> changes = const [];

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() => loading = true);
    final r = await widget.fs.exec('git status --porcelain=v1 -b 2>&1');
    if (!mounted) return;
    setState(() {
      loading = false;
      unavailable = null;
      notRepo = false;
      if (r.code == 127 || r.out.contains('not found') && r.out.contains('git')) {
        unavailable = widget.fs.isRemote
            ? tr('git is not installed on the host.', 'git n\'est pas installé sur l\'hôte.')
            : tr('git is not available on the phone.\nOpen the project through an SSH host, or install the built-in Linux environment.', 'git n\'est pas disponible sur le téléphone.\nOuvrez le projet via un hôte SSH, ou attendez l\'environnement Linux intégré.');
      } else if (!r.ok && r.out.contains('not a git repository')) {
        notRepo = true;
      } else if (r.ok) {
        final s = parseGitStatus(r.out);
        branch = s.branch;
        changes = s.changes;
      } else {
        unavailable = r.out.trim();
      }
    });
    widget.onStatus(unavailable == null && !notRepo ? branch : null, changes.length);
  }

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  Future<void> _commit({bool push = false}) async {
    final msg = _msg.text.trim();
    if (msg.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Commit message required', 'Message de commit requis'))));
      return;
    }
    // Staged files only when something is staged (like every IDE), else all.
    final add = changes.any((c) => c.staged) ? '' : 'git add -A && ';
    final r = await widget.fs.exec('${add}git commit -q -m ${_q(msg)} 2>&1');
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(r.ok ? tr('Commit created', 'Commit créé') : r.out.trim().split('\n').take(3).join('\n'))));
    if (r.ok) {
      _msg.clear();
      if (push) widget.runInTerminal('git push', 'git push');
    }
    refresh();
  }

  Future<void> _git(String cmd, String ok) async {
    final r = await widget.fs.exec('$cmd 2>&1');
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(r.ok ? ok : r.out.trim().split('\n').take(4).join('\n'))));
    refresh();
  }

  Future<void> _fileMenu(GitChange c) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(dense: true, title: Text(c.path, style: Ide.code(size: 12.5))),
            if (c.unstaged)
              ListTile(
                leading: const Icon(Icons.add_circle_outline, color: Ide.added),
                title: Text(tr('Stage', 'Indexer (stage)')),
                onTap: () => Navigator.pop(ctx, 'stage'),
              ),
            if (c.staged)
              ListTile(
                leading: const Icon(Icons.remove_circle_outline),
                title: Text(tr('Unstage', 'Retirer de l\'index (unstage)')),
                onTap: () => Navigator.pop(ctx, 'unstage'),
              ),
            ListTile(
              leading: const Icon(Icons.undo_rounded, color: Ide.error),
              title: Text(c.letter == 'U' ? tr('Delete this untracked file', 'Supprimer ce fichier non suivi') : tr('Discard changes', 'Annuler les modifications')),
              onTap: () => Navigator.pop(ctx, 'discard'),
            ),
            if (c.letter != 'U')
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(tr('File history', 'Historique du fichier')),
                onTap: () => Navigator.pop(ctx, 'history'),
              ),
            if (c.letter != 'D')
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: Text(tr('Open', 'Ouvrir')),
                onTap: () => Navigator.pop(ctx, 'open'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || v == null) return;
    final q = _q(c.path);
    switch (v) {
      case 'stage':
        await _git('git add -- $q', tr('Staged', 'Indexé'));
      case 'unstage':
        await _git('git restore --staged -- $q', tr('Unstaged', 'Retiré de l\'index'));
      case 'discard':
        final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: Text(c.letter == 'U' ? tr('Delete “${c.path}”?', 'Supprimer « ${c.path} » ?') : tr('Discard changes to “${c.path}”?', 'Annuler les modifications de « ${c.path} » ?')),
            content: Text(tr('This cannot be undone.', 'Cette action est irréversible.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Garder')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Ide.error),
                onPressed: () => Navigator.pop(d, true),
                child: Text(tr('Discard changes', 'Annuler les modifications')),
              ),
            ],
          ),
        );
        if (ok != true) return;
        await _git(
          c.letter == 'U' ? 'git clean -f -- $q' : 'git restore --staged --worktree --source=HEAD -- $q',
          tr('Changes discarded', 'Modifications annulées'),
        );
      case 'history':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GitHistoryScreen(fs: widget.fs, path: c.path)));
      case 'open':
        widget.onOpen(c.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = unavailable == null && !notRepo;
    final actions = [
      IconButton(tooltip: tr('Refresh', 'Actualiser'), onPressed: refresh, icon: const Icon(Icons.refresh_rounded)),
      if (repo) ...[
        IconButton(
          tooltip: 'Branches',
          onPressed: () => showBranchSheet(context, widget.fs, onChanged: refresh),
          icon: const Icon(Icons.call_split_rounded),
        ),
        IconButton(
          tooltip: tr('History', 'Historique'),
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => GitHistoryScreen(fs: widget.fs))),
          icon: const Icon(Icons.history_rounded),
        ),
        PopupMenuButton<String>(
          tooltip: tr('More', 'Plus'),
          icon: const Icon(Icons.more_vert_rounded, size: 20),
          onSelected: (v) => switch (v) {
            'pull' => widget.runInTerminal('git pull --rebase', 'git pull'),
            'push' => widget.runInTerminal('git push', 'git push'),
            'fetch' => widget.runInTerminal('git fetch --all --prune', 'git fetch'),
            'stash' => _git('git stash push -u -m mobcode', tr('Changes stashed', 'Modifications mises de côté (stash)')),
            'pop' => _git('git stash pop', tr('Stash reapplied', 'Stash réappliqué')),
            'stageAll' => _git('git add -A', tr('Everything staged', 'Tout est indexé')),
            'unstageAll' => _git('git reset -q', tr('Index cleared', 'Index vidé')),
            'amend' => _git('git commit --amend --no-edit -q', tr('Last commit amended', 'Dernier commit complété')),
            _ => null,
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'pull', child: Text('Pull (rebase)')),
            PopupMenuItem(value: 'push', child: Text('Push')),
            PopupMenuItem(value: 'fetch', child: Text('Fetch')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'stageAll', child: Text(tr('Stage all', 'Tout indexer'))),
            PopupMenuItem(value: 'unstageAll', child: Text(tr('Unstage all', 'Tout retirer de l\'index'))),
            PopupMenuItem(value: 'amend', child: Text(tr('Add to last commit (amend)', 'Ajouter au dernier commit (amend)'))),
            PopupMenuDivider(),
            PopupMenuItem(value: 'stash', child: Text(tr('Stash changes', 'Mettre de côté (stash)'))),
            PopupMenuItem(value: 'pop', child: Text(tr('Reapply stash', 'Réappliquer le stash'))),
          ],
        ),
      ],
    ];
    Widget body;
    if (loading && changes.isEmpty) {
      body = const Center(child: CircularProgressIndicator(strokeWidth: 2));
    } else if (unavailable != null) {
      body = _Empty(icon: Icons.call_split_rounded, text: unavailable!);
    } else if (notRepo) {
      body = _Empty(
        icon: Icons.call_split_rounded,
        text: tr('This folder is not a git repository.', 'Ce dossier n\'est pas un dépôt git.'),
        action: FilledButton.tonal(
          onPressed: () async {
            await widget.fs.exec('git init');
            refresh();
          },
          child: Text(tr('Initialize repository', 'Initialiser le dépôt')),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: TextField(
              controller: _msg,
              minLines: 1,
              maxLines: 4,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(hintText: tr('Message (commit on “${branch ?? 'HEAD'}”)', 'Message (valider sur « ${branch ?? 'HEAD'} »)')),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: changes.isEmpty ? null : _commit,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      changes.any((c) => c.staged)
                          ? 'Valider l\'index (${changes.where((c) => c.staged).length})'
                          : 'Valider ${changes.isEmpty ? '' : '(${changes.length})'}',
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: tr('Commit and push', 'Valider et pousser'),
                  onPressed: changes.isEmpty ? null : () => _commit(push: true),
                  icon: const Icon(Icons.publish_rounded, size: 18),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            child: Text('MODIFICATIONS', style: Ide.label.copyWith(fontSize: 10.5)),
          ),
          Expanded(
            child: changes.isEmpty
                ? _Empty(icon: Icons.check_circle_outline, text: tr('No changes', 'Aucune modification'))
                : ListView(
                    children: [
                      for (final c in changes)
                        InkWell(
                          onLongPress: () => _fileMenu(c),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DiffScreen(
                                fs: widget.fs,
                                relPath: c.path,
                                untracked: c.letter == 'U',
                                onOpen: () => widget.onOpen(c.path),
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            child: Row(
                              children: [
                                FileIcon(c.path.split('/').last, size: 15),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: c.path.split('/').last,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: c.color,
                                            decoration: c.letter == 'D' ? TextDecoration.lineThrough : null,
                                          ),
                                        ),
                                        if (c.path.contains('/'))
                                          TextSpan(
                                            text: '  ${c.path.substring(0, c.path.lastIndexOf('/'))}',
                                            style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                                          ),
                                      ],
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (c.staged)
                                  Padding(
                                    padding: EdgeInsets.only(right: 6),
                                    child: Tooltip(
                                      message: tr('Staged', 'Indexé'),
                                      child: Icon(Icons.check_circle_rounded, size: 14, color: Ide.added),
                                    ),
                                  ),
                                Text(
                                  c.letter,
                                  style: Ide.code(size: 12, color: c.color, weight: FontWeight.w700),
                                ),
                                InkWell(
                                  onTap: () => _fileMenu(c),
                                  child: const Padding(
                                    padding: EdgeInsets.only(left: 6),
                                    child: Icon(Icons.more_vert_rounded, size: 16, color: Ide.textFaint),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ViewHeader(branch == null ? tr('Source control', 'Contrôle de source') : 'Git · $branch', actions: actions),
        Expanded(child: body),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Empty({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 34, color: Ide.textFaint),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Ide.textMuted, fontSize: 13),
          ),
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- run

class RunView extends StatefulWidget {
  final TaskLauncher launcher;
  final String? openFile;
  final void Function(PluginManifest plugin, TaskSpec task) onRun;
  const RunView({super.key, required this.launcher, required this.openFile, required this.onRun});

  @override
  State<RunView> createState() => _RunViewState();
}

class _RunViewState extends State<RunView> {
  late Future<List<TaskGroup>> _groups = widget.launcher.available(widget.openFile);

  @override
  void didUpdateWidget(RunView old) {
    super.didUpdateWidget(old);
    if (old.openFile != widget.openFile) _groups = widget.launcher.available(widget.openFile);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ViewHeader(
          tr('Run & deploy', 'Exécuter & déployer'),
          actions: [
            IconButton(
              tooltip: tr('Refresh', 'Actualiser'),
              onPressed: () => setState(() => _groups = widget.launcher.available(widget.openFile)),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        Expanded(
          child: FutureBuilder(
            future: _groups,
            builder: (context, snap) {
              if (!snap.hasData) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
              final groups = snap.data!;
              return ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  for (final g in groups) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                      child: Row(
                        children: [
                          Text(g.plugin.name.toUpperCase(), style: Ide.label.copyWith(fontSize: 10.5)),
                          const SizedBox(width: 6),
                          _KindChip(g.plugin.kind),
                        ],
                      ),
                    ),
                    for (final t in g.tasks)
                      InkWell(
                        onTap: () => widget.onRun(g.plugin, t),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            children: [
                              Icon(
                                g.plugin.kind == PluginKind.deploy
                                    ? Icons.rocket_launch_outlined
                                    : (t.background ? Icons.all_inclusive_rounded : Icons.play_arrow_rounded),
                                size: 18,
                                color: g.plugin.kind == PluginKind.deploy ? Ide.info : Ide.success,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(t.label, style: const TextStyle(fontSize: 13.5)),
                                    Text(
                                      t.command == 'mobcode:serve'
                                          ? tr('Built into MobCode, nothing to install', 'Intégré à MobCode, rien à installer')
                                          : t.command,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Ide.code(size: 11, color: Ide.textFaint),
                                    ),
                                  ],
                                ),
                              ),
                              if (t.target == RunTarget.remote)
                                Tooltip(
                                  message: tr('Runs on the remote host', 'S\'exécute sur l\'hôte distant'),
                                  child: Icon(Icons.cloud_outlined, size: 16, color: Ide.textFaint),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(side: const BorderSide(color: Ide.divider)),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PluginsScreen()));
                        if (mounted) setState(() => _groups = widget.launcher.available(widget.openFile));
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(tr('AI agents, tools, deployments…', 'Agents IA, outils, déploiements…')),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _KindChip extends StatelessWidget {
  final PluginKind kind;
  const _KindChip(this.kind);
  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (kind) {
      PluginKind.language => (tr('language', 'langage'), Ide.textFaint),
      PluginKind.framework => ('framework', Ide.accent),
      PluginKind.tool => ('outil', Color(0xFFCF8E6D)),
      PluginKind.deploy => (tr('deployment', 'déploiement'), Ide.info),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label, style: TextStyle(fontSize: 9.5, color: color)),
    );
  }
}

// ---------------------------------------------------------------- extensions

class ExtensionsView extends StatefulWidget {
  /// Plugins detected in the project (shown first).
  final List<String> detected;
  const ExtensionsView({super.key, this.detected = const []});
  @override
  State<ExtensionsView> createState() => _ExtensionsViewState();
}

class _ExtensionsViewState extends State<ExtensionsView> {
  String filter = '';
  Set<String>? installed;

  @override
  void initState() {
    super.initState();
    LinuxEnv.instance.installedPackages(provides: AppServices.instance.registry.all.expand((m) => m.packages)).then((
      s,
    ) {
      if (mounted) setState(() => installed = LinuxEnv.instance.isReady ? s : null);
    });
  }

  void _open(PluginManifest m) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PluginDetailScreen(plugin: m)));

  @override
  Widget build(BuildContext context) {
    final reg = AppServices.instance.registry;
    final q = filter.toLowerCase();
    final detected = [for (final id in widget.detected) ?reg[id]];
    final list =
        reg.all
            .where((m) => q.isEmpty || m.name.toLowerCase().contains(q) || m.description.toLowerCase().contains(q))
            .toList()
          ..sort((a, b) => a.kind != b.kind ? a.kind.index - b.kind.index : a.name.compareTo(b.name));
    Widget card(PluginManifest m) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: PluginCard(plugin: m, tools: toolState(m, installed), compact: true, onTap: () => _open(m)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ViewHeader(
          'Extensions (${reg.length})',
          actions: [
            IconButton(
              tooltip: tr('Open the store', 'Ouvrir le store'),
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => PluginsScreen(detected: widget.detected))),
              icon: const Icon(Icons.storefront_outlined),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: TextField(
            onChanged: (v) => setState(() => filter = v),
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tr('Search extensions', 'Rechercher une extension'),
              prefixIcon: Icon(Icons.search, size: 18),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (q.isEmpty && detected.isNotEmpty) ...[
                IdeSection(tr('This project', 'Ce projet'), padding: EdgeInsets.fromLTRB(14, 4, 14, 6)),
                for (final m in detected) card(m),
                IdeSection(tr('All', 'Toutes'), padding: EdgeInsets.fromLTRB(14, 12, 14, 6)),
              ],
              for (final m in list) card(m),
            ],
          ),
        ),
      ],
    );
  }
}
