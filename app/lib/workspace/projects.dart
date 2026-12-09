import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'project_fs.dart';
import 'templates.dart';
import '../l10n.dart';

/// A project is either local (files in the app's storage) or remote (files on
/// an SSH host, edited over SFTP). Local projects may also be linked to a
/// remote host so heavy tasks (`target: remote`) run there.
class Project {
  final String id;
  final String name;

  /// Local directory, or null for a remote-only project.
  final String? localPath;
  final String? sshProfileId;

  /// Project directory on the SSH host.
  final String? remotePath;
  final DateTime lastOpened;

  /// File name whose icon represents the project (from its template).
  final String? iconFile;

  const Project({
    required this.id,
    required this.name,
    this.localPath,
    this.sshProfileId,
    this.remotePath,
    required this.lastOpened,
    this.iconFile,
  });

  bool get isRemote => localPath == null;
  bool get hasRemote => sshProfileId != null && remotePath != null;

  Project copyWith({String? sshProfileId, String? remotePath, DateTime? lastOpened, bool unlink = false}) => Project(
    id: id,
    name: name,
    localPath: localPath,
    sshProfileId: unlink ? null : (sshProfileId ?? this.sshProfileId),
    remotePath: unlink ? null : (remotePath ?? this.remotePath),
    lastOpened: lastOpened ?? this.lastOpened,
    iconFile: iconFile,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'localPath': localPath,
    'sshProfileId': sshProfileId,
    'remotePath': remotePath,
    'lastOpened': lastOpened.toIso8601String(),
    'iconFile': iconFile,
  };

  factory Project.fromJson(Map<String, dynamic> j) => Project(
    id: j['id'] as String,
    name: j['name'] as String,
    localPath: j['localPath'] as String?,
    sshProfileId: j['sshProfileId'] as String?,
    remotePath: j['remotePath'] as String?,
    lastOpened: DateTime.tryParse(j['lastOpened'] as String? ?? '') ?? DateTime.now(),
    iconFile: j['iconFile'] as String?,
  );
}

class ProjectStore {
  static const _key = 'projects';

  static Future<Directory> projectsDir() async {
    final base = await getApplicationDocumentsDirectory();
    final d = Directory(p.join(base.path, 'projects'));
    await d.create(recursive: true);
    return d;
  }

  Future<List<Project>> list() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    final all = raw == null
        ? <Project>[]
        : (jsonDecode(raw) as List).map((e) => Project.fromJson(e as Map<String, dynamic>)).toList();
    return all..sort((a, b) => b.lastOpened.compareTo(a.lastOpened));
  }

  Future<void> save(Project project) async {
    final all = (await list()).where((x) => x.id != project.id).toList()..add(project);
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(all.map((x) => x.toJson()).toList()));
  }

  /// Removes the project from the list. Local files are deleted only when
  /// [deleteFiles] is true (the UI asks explicitly).
  Future<void> remove(Project project, {bool deleteFiles = false}) async {
    final all = (await list()).where((x) => x.id != project.id).toList();
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(all.map((x) => x.toJson()).toList()));
    if (deleteFiles && project.localPath != null) {
      final d = Directory(project.localPath!);
      if (await d.exists()) await d.delete(recursive: true);
    }
  }

  static final _validName = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  static String? validateName(String name) {
    if (!_validName.hasMatch(name) || name == '.' || name == '..') {
      return tr('Invalid name (letters, digits, . _ - ; 64 max)', 'Nom invalide (lettres, chiffres, . _ - ; 64 max)');
    }
    return null;
  }

  /// Creates a local project, optionally from a template. Returns the
  /// project and the path of the file to open first.
  Future<(Project, String?)> createLocal(String name, {ProjectTemplate? template}) async {
    final err = validateName(name);
    if (err != null) throw ArgumentError(err);
    final dir = Directory(p.join((await projectsDir()).path, name));
    var writeTemplate = template != null;
    if (await dir.exists()) {
      if ((await list()).any((x) => x.localPath == dir.path)) {
        throw ArgumentError(tr('Project “$name” already exists', 'Le projet « $name » existe déjà'));
      }
      // Folder left behind (interrupted creation, app reinstall): adopt it
      // instead of refusing; never overwrite files that are already there.
      writeTemplate = writeTemplate && await dir.list().isEmpty;
    }
    await dir.create(recursive: true);
    String? entry;
    if (writeTemplate) {
      for (final MapEntry(key: rel, value: content) in template!.render(name).entries) {
        final f = File(p.join(dir.path, rel));
        await f.parent.create(recursive: true);
        await f.writeAsString(content);
      }
      entry = p.join(dir.path, template.entry);
    }
    final project = Project(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      localPath: dir.path,
      lastOpened: DateTime.now(),
      iconFile: template?.iconFile,
    );
    await save(project);
    return (project, entry);
  }

  /// Writes a template into [remoteDir] on an SSH host (through an open
  /// SFTP filesystem rooted at the login directory) and registers it.
  Future<(Project, String)> createRemote(
    String name,
    String profileId,
    SftpFs home,
    String remoteDir,
    ProjectTemplate template,
  ) async {
    final err = validateName(name);
    if (err != null) throw ArgumentError(err);
    final root = home.ctx.join(home.root, remoteDir);
    final exists = await home.exec('test -e ${_q(root)}');
    if (exists.ok) throw ArgumentError(tr('“$remoteDir” already exists on the host', '« $remoteDir » existe déjà sur l\'hôte'));
    for (final MapEntry(key: rel, value: content) in template.render(name).entries) {
      final path = home.ctx.join(root, rel);
      final mk = await home.exec('mkdir -p ${_q(home.ctx.dirname(path))}');
      if (!mk.ok) throw StateError(mk.out.trim());
      await home.write(path, content);
    }
    final project = Project(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      sshProfileId: profileId,
      remotePath: remoteDir,
      lastOpened: DateTime.now(),
      iconFile: template.iconFile,
    );
    await save(project);
    return (project, home.ctx.join(root, template.entry));
  }

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  Future<Project> addRemote(String name, String sshProfileId, String remotePath) async {
    final project = Project(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      sshProfileId: sshProfileId,
      remotePath: remotePath,
      lastOpened: DateTime.now(),
    );
    await save(project);
    return project;
  }
}
