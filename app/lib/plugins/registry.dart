import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'plugin.dart';
import '../l10n.dart';

/// Plugin registry. Same semantics as `core/src/plugin.rs` and
/// `core/src/task.rs` so behaviour is identical with or without the native core.
class PluginRegistry {
  final Map<String, PluginManifest> _plugins = {};

  /// Manifests that failed to load: path → error. Reported, never fatal.
  final Map<String, String> errors = {};

  Iterable<PluginManifest> get all => _plugins.values;
  int get length => _plugins.length;
  PluginManifest? operator [](String id) => _plugins[id];

  void add(PluginManifest m) => _plugins[m.id] = m;

  void addAllFromJson(List<dynamic> manifests, {String origin = 'bundle'}) {
    for (final raw in manifests) {
      try {
        add(PluginManifest.fromJson(raw as Map<String, dynamic>));
      } catch (e) {
        errors['$origin:${(raw as Map?)?['id'] ?? '?'}'] = '$e';
      }
    }
  }

  /// Loads every `<dir>/<id>/plugin.json`; later loads override same ids,
  /// so user plugins can replace built-in ones.
  Future<void> loadDir(Directory dir) async {
    if (!await dir.exists()) return;
    final entries = await dir.list().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final e in entries.whereType<Directory>()) {
      final f = File(p.join(e.path, 'plugin.json'));
      if (!await f.exists()) continue;
      try {
        add(PluginManifest.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } catch (err) {
        errors[f.path] = '$err';
      }
    }
  }

  /// Language for a path: exact filename first, then longest extension.
  PluginManifest? languageFor(String path) {
    final name = p.basename(path);
    final langs = _plugins.values.where((m) => m.kind == PluginKind.language);
    for (final m in langs) {
      if (m.filenames.contains(name)) return m;
    }
    final lower = name.toLowerCase();
    PluginManifest? best;
    var bestLen = -1;
    for (final m in langs) {
      for (final e in m.extensions) {
        if (lower.endsWith('.${e.toLowerCase()}') && e.length > bestLen) {
          best = m;
          bestLen = e.length;
        }
      }
    }
    return best;
  }

  /// Plugins detected in a project root, frameworks first.
  Future<List<PluginManifest>> detectProject(String root) async {
    final found = <PluginManifest>[];
    for (final m in _plugins.values) {
      if (m.kind == PluginKind.deploy || m.detect.isEmpty) continue;
      for (final marker in m.detect) {
        if (await markerMatches(root, marker, m.detectContains)) {
          found.add(m);
          break;
        }
      }
    }
    // Frameworks first (most specific tasks), then tools, then languages.
    int rank(PluginKind k) => switch (k) {
      PluginKind.framework => 0,
      PluginKind.tool => 1,
      _ => 2,
    };
    found.sort((a, b) {
      final r = rank(a.kind) - rank(b.kind);
      return r != 0 ? r : a.id.compareTo(b.id);
    });
    return found;
  }

  static Future<bool> markerMatches(String root, String marker, String? contains) async {
    if (marker.endsWith('/')) {
      return Directory(p.join(root, marker.substring(0, marker.length - 1))).exists();
    }
    if (marker.startsWith('*.')) {
      final ext = marker.substring(1);
      try {
        return await Directory(root).list().any((e) => e is File && p.extension(e.path) == ext);
      } on FileSystemException {
        return false;
      }
    }
    final f = File(p.join(root, marker));
    if (!await f.exists()) return false;
    if (contains == null) return true;
    try {
      return (await f.readAsString()).contains(contains);
    } on FileSystemException {
      return false;
    }
  }
}

/// A task ready to run.
class ResolvedTask {
  final String pluginId;
  final TaskSpec spec;
  final String command;
  final String cwd;

  const ResolvedTask(this.pluginId, this.spec, this.command, this.cwd);
}

String shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

bool _isShellVariable(String name) =>
    name.isNotEmpty && (RegExp(r'^[A-Z_]').hasMatch(name) || RegExp(r'[^A-Za-z0-9]').hasMatch(name));

/// Expand `${...}` editor variables, shell-quoting every value. Throws
/// [ArgumentError] on unknown variables or a missing file for file tasks.
ResolvedTask resolveTask(String pluginId, TaskSpec t, String workspace, String? file) {
  if (t.scope == 'file' && file == null) {
    throw ArgumentError(tr('Task “${t.label}” needs an open file', 'La tâche « ${t.label} » nécessite un fichier ouvert'));
  }
  String needFile(String name) => file ?? (throw ArgumentError(tr('\${$name} used with no open file', '\${$name} utilisé sans fichier ouvert')));
  String lookup(String name) => switch (name) {
    'workspace' => workspace,
    'file' => needFile(name),
    'fileRelative' =>
      p.isWithin(workspace, needFile(name)) ? p.relative(needFile(name), from: workspace) : needFile(name),
    'fileBasename' => p.basename(needFile(name)),
    'fileStem' => p.basenameWithoutExtension(needFile(name)),
    'fileDir' => p.dirname(needFile(name)),
    _ => throw ArgumentError('Variable inconnue \${$name}'),
  };

  final out = StringBuffer();
  var rest = t.command;
  while (true) {
    final start = rest.indexOf(r'${');
    if (start < 0) break;
    out.write(rest.substring(0, start));
    final end = rest.indexOf('}', start + 2);
    if (end < 0) throw ArgumentError('\${ non fermé dans "${t.command}"');
    final name = rest.substring(start + 2, end);
    out.write(_isShellVariable(name) ? rest.substring(start, end + 1) : shellQuote(lookup(name)));
    rest = rest.substring(end + 1);
  }
  out.write(rest);
  return ResolvedTask(pluginId, t, out.toString(), workspace);
}
