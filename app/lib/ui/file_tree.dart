import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../workspace/project_fs.dart';
import 'theme/ide_theme.dart';
import 'widgets/file_icon.dart';
import '../l10n.dart';

/// Lazily-loaded file tree: a directory is listed only when expanded, so a
/// project with 100k files opens instantly.
class FileTree extends StatefulWidget {
  final ProjectFs fs;
  final void Function(FsEntry file) onOpen;
  final String? selectedPath;

  /// Install a built .apk on this phone (long-press menu).
  final void Function(FsEntry apk)? onInstallApk;

  /// Local history of a file (versions saved in MobCode).
  final void Function(FsEntry file)? onHistory;

  const FileTree({
    super.key,
    required this.fs,
    required this.onOpen,
    this.selectedPath,
    this.onInstallApk,
    this.onHistory,
  });

  @override
  State<FileTree> createState() => FileTreeState();
}

class FileTreeState extends State<FileTree> {
  final _children = <String, List<FsEntry>>{};
  final _expanded = <String>{};
  final _errors = <String, String>{};

  @override
  void initState() {
    super.initState();
    _expanded.add(widget.fs.root);
    _load(widget.fs.root);
  }

  Future<void> _load(String dir) async {
    try {
      final entries = await widget.fs.list(dir);
      if (mounted) setState(() => _children[dir] = entries);
    } catch (e) {
      if (mounted) setState(() => _errors[dir] = '$e');
    }
  }

  /// Re-list every expanded directory (after create/rename/delete or git pull).
  Future<void> refresh() async {
    _errors.clear();
    await Future.wait(_expanded.map(_load));
  }

  void _toggle(FsEntry dir) {
    setState(() {
      if (!_expanded.remove(dir.path)) {
        _expanded.add(dir.path);
        if (!_children.containsKey(dir.path)) _load(dir.path);
      }
    });
  }

  List<(FsEntry, int)> _visible() {
    final out = <(FsEntry, int)>[];
    void walk(String dir, int depth) {
      for (final e in _children[dir] ?? const <FsEntry>[]) {
        out.add((e, depth));
        if (e.isDir && _expanded.contains(e.path)) walk(e.path, depth + 1);
      }
    }

    walk(widget.fs.root, 0);
    return out;
  }

  Future<String?> _ask(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
        ],
      ),
    );
  }

  bool _validName(String n) => n.isNotEmpty && !n.contains('/') && n != '.' && n != '..';

  Future<void> _guard(Future<void> Function() op) async {
    try {
      await op();
      await refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> createIn(String dir, {required bool folder}) async {
    final name = await _ask(folder ? tr('New folder', 'Nouveau dossier') : tr('New file', 'Nouveau fichier'));
    if (name == null || !_validName(name.trim())) return;
    final path = widget.fs.ctx.join(dir, name.trim());
    await _guard(() async {
      folder ? await widget.fs.createDir(path) : await widget.fs.write(path, '');
      _expanded.add(dir);
    });
    if (!folder) widget.onOpen(FsEntry(path, name.trim(), false, 0));
  }

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// "name copy.ext", "name copy 2.ext"… next to the original.
  Future<String> _copyName(FsEntry e) async {
    final ctx = widget.fs.ctx;
    final dir = ctx.dirname(e.path);
    final ext = e.isDir ? '' : ctx.extension(e.name);
    final stem = ext.isEmpty ? e.name : e.name.substring(0, e.name.length - ext.length);
    final siblings = {for (final x in await widget.fs.list(dir)) x.name};
    var n = 1;
    String name() => tr('$stem copy${n == 1 ? '' : ' $n'}$ext', '$stem copie${n == 1 ? '' : ' $n'}$ext');
    while (siblings.contains(name())) {
      n++;
    }
    return ctx.join(dir, name());
  }

  /// Copies files picked anywhere on the phone (Downloads, photos, Drive…) into [dir].
  Future<void> importInto(String dir) async {
    final List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(dialogTitle: tr('Import into project', 'Importer dans le projet'));
    } catch (e) {
      return _snack('$e');
    }
    if (picked.isEmpty) return;
    await _guard(() async {
      for (final f in picked) {
        await widget.fs.writeBytes(widget.fs.ctx.join(dir, f.name), f.readAsByteStream());
      }
      _expanded.add(dir);
    });
    _snack(tr('${picked.length} file${picked.length > 1 ? 's' : ''} imported', '${picked.length} fichier${picked.length > 1 ? 's' : ''} importé${picked.length > 1 ? 's' : ''}'));
  }

  /// Hands a file to another app (mail, Drive, messaging, another editor).
  Future<void> _share(FsEntry e) async {
    try {
      var path = e.path;
      if (widget.fs.isRemote) {
        final tmp = File('${(await getTemporaryDirectory()).path}/${e.name}');
        await tmp.writeAsBytes(await widget.fs.readBytes(e.path, max: 64 * 1024 * 1024));
        path = tmp.path;
      }
      await SharePlus.instance.share(ShareParams(files: [XFile(path)], subject: e.name));
    } catch (err) {
      _snack('$err');
    }
  }

  Future<void> _menu(FsEntry e) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(e.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (e.isDir) ...[
              ListTile(
                leading: const Icon(Icons.note_add),
                title: Text(tr('New file', 'Nouveau fichier')),
                onTap: () => Navigator.pop(ctx, 'file'),
              ),
              ListTile(
                leading: const Icon(Icons.create_new_folder),
                title: Text(tr('New folder', 'Nouveau dossier')),
                onTap: () => Navigator.pop(ctx, 'dir'),
              ),
            ],
            if (!e.isDir && e.name.toLowerCase().endsWith('.apk') && widget.onInstallApk != null)
              ListTile(
                leading: const Icon(Icons.install_mobile_rounded),
                title: Text(tr('Install on this phone', 'Installer sur ce téléphone')),
                onTap: () => Navigator.pop(ctx, 'apk'),
              ),
            if (e.isDir)
              ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: Text(tr('Import files from the phone', 'Importer des fichiers du téléphone')),
                onTap: () => Navigator.pop(ctx, 'import'),
              ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: Text(tr('Rename', 'Renommer')),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: Text(tr('Duplicate', 'Dupliquer')),
              onTap: () => Navigator.pop(ctx, 'duplicate'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: Text(tr('Move to…', 'Déplacer vers…')),
              onTap: () => Navigator.pop(ctx, 'move'),
            ),
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: Text(tr('Copy relative path', 'Copier le chemin relatif')),
              onTap: () => Navigator.pop(ctx, 'path'),
            ),
            if (!e.isDir) ...[
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: Text(tr('Share / export', 'Partager / exporter')),
                onTap: () => Navigator.pop(ctx, 'share'),
              ),
              if (widget.onHistory != null)
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: Text(tr('Local history', 'Historique local')),
                  onTap: () => Navigator.pop(ctx, 'history'),
                ),
            ],
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: Text(tr('Delete', 'Supprimer')),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'apk':
        widget.onInstallApk?.call(e);
      case 'file':
      case 'dir':
        await createIn(e.path, folder: action == 'dir');
      case 'import':
        await importInto(e.path);
      case 'duplicate':
        final dst = await _copyName(e);
        final rel = widget.fs.relative;
        await _guard(() async {
          final r = await widget.fs.exec('cp -R -- ${_q(rel(e.path))} ${_q(rel(dst))}');
          if (!r.ok) throw r.out.trim();
        });
      case 'move':
        final rel = widget.fs.relative(widget.fs.ctx.dirname(e.path));
        final dest = await _ask(tr('Move “${e.name}” to folder', 'Déplacer « ${e.name} » vers le dossier'), initial: rel == '.' ? '' : rel);
        if (dest == null) return;
        final target = widget.fs.ctx.normalize(widget.fs.ctx.join(widget.fs.root, dest.trim(), e.name));
        if (!target.startsWith(widget.fs.root)) return _snack(tr('Destination is outside the project', 'Destination hors du projet'));
        await _guard(() async {
          await widget.fs.createDir(widget.fs.ctx.dirname(target));
          await widget.fs.rename(e.path, target);
        });
      case 'path':
        await Clipboard.setData(ClipboardData(text: widget.fs.relative(e.path)));
        _snack(tr('Path copied', 'Chemin copié'));
      case 'share':
        await _share(e);
      case 'history':
        widget.onHistory?.call(e);
      case 'rename':
        final name = await _ask(tr('Rename', 'Renommer'), initial: e.name);
        if (name == null || !_validName(name.trim()) || name.trim() == e.name) return;
        await _guard(() => widget.fs.rename(e.path, widget.fs.ctx.join(widget.fs.ctx.dirname(e.path), name.trim())));
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Delete “${e.name}”?', 'Supprimer « ${e.name} » ?')),
            content: Text(
              e.isDir ? tr('The folder and everything in it will be deleted.', 'Le dossier et tout son contenu seront supprimés.') : tr('This cannot be undone.', 'Cette action est définitive.'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'Annuler'))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Delete', 'Supprimer')),
              ),
            ],
          ),
        );
        if (ok == true) await _guard(() => widget.fs.delete(e.path, isDir: e.isDir));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rootError = _errors[widget.fs.root];
    if (rootError != null) {
      return Center(
        child: Padding(padding: const EdgeInsets.all(16), child: Text(rootError)),
      );
    }
    if (!_children.containsKey(widget.fs.root)) return const Center(child: CircularProgressIndicator());
    final items = _visible();
    if (items.isEmpty) {
      return Center(
        child: Text(tr('Empty folder', 'Dossier vide'), style: TextStyle(color: Ide.textFaint)),
      );
    }
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: items.length,
        itemExtent: 32,
        itemBuilder: (_, i) {
          final (e, depth) = items[i];
          final selected = e.path == widget.selectedPath;
          final open = e.isDir && _expanded.contains(e.path);
          return InkWell(
            onTap: () => e.isDir ? _toggle(e) : widget.onOpen(e),
            onLongPress: () => _menu(e),
            child: Container(
              color: selected ? Ide.accentSoft : null,
              padding: const EdgeInsets.only(left: 6),
              child: Row(
                children: [
                  // Indent guides make deep trees readable on a narrow screen.
                  for (var d = 0; d < depth; d++)
                    Container(
                      width: 14,
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: 1,
                        height: 32,
                        margin: const EdgeInsets.only(left: 6),
                        color: Ide.divider,
                      ),
                    ),
                  SizedBox(
                    width: 16,
                    child: e.isDir
                        ? Icon(
                            open ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                            size: 16,
                            color: Ide.textFaint,
                          )
                        : null,
                  ),
                  const SizedBox(width: 2),
                  FileIcon(e.name, isDir: e.isDir, open: open, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      e.name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: selected ? Ide.text : const Color(0xFFCED0D6)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
