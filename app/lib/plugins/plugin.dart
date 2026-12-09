/// Plugin manifest model — mirrors `core/src/plugin.rs` (same JSON schema).
library;

import '../l10n.dart';

enum PluginKind { language, framework, tool, deploy }

enum RunTarget { auto, local, remote }

class LspSpec {
  final String command;
  final List<String> args;
  final String? install;

  /// LSP `initializationOptions`; strings may contain `\${npmGlobalRoot}`.
  final Map<String, dynamic>? initOptions;

  const LspSpec({required this.command, this.args = const [], this.install, this.initOptions});

  factory LspSpec.fromJson(Map<String, dynamic> j) => LspSpec(
    command: j['command'] as String,
    args: _strings(j['args']),
    install: j['install'] as String?,
    initOptions: j['init_options'] as Map<String, dynamic>?,
  );
}

/// Makes a project ready before its tasks run (install dependencies,
/// configure a build dir…). `check` exits 0 when ready; otherwise `run` first.
class PrepareSpec {
  final String labelEn;
  final String? labelFr;
  final String check;
  final String run;
  const PrepareSpec({required String label, this.labelFr, required this.check, required this.run}) : labelEn = label;

  String get label => tr(labelEn, labelFr ?? labelEn);

  factory PrepareSpec.fromJson(Map<String, dynamic> j) => PrepareSpec(
    label: j['label'] as String,
    labelFr: j['label_fr'] as String?,
    check: j['check'] as String,
    run: j['run'] as String,
  );
}

class TaskSpec {
  final String id;
  final String labelEn;
  final String? labelFr;
  final String command;
  final String scope; // file | project
  final RunTarget target;
  final bool background;

  const TaskSpec({
    required this.id,
    required String label,
    this.labelFr,
    required this.command,
    this.scope = 'project',
    this.target = RunTarget.auto,
    this.background = false,
  }) : labelEn = label;

  String get label => tr(labelEn, labelFr ?? labelEn);

  factory TaskSpec.fromJson(Map<String, dynamic> j) => TaskSpec(
    id: j['id'] as String,
    label: j['label'] as String,
    labelFr: j['label_fr'] as String?,
    command: j['command'] as String,
    scope: (j['scope'] as String?) ?? 'project',
    target: RunTarget.values.byName((j['target'] as String?) ?? 'auto'),
    background: (j['background'] as bool?) ?? false,
  );
}

class PluginManifest {
  final String id;
  final String name;
  final PluginKind kind;
  final String descriptionEn;
  final String? descriptionFr;
  String get description => tr(descriptionEn, descriptionFr ?? descriptionEn);
  final List<String> extends_;

  /// Development domains: general, web, mobile, backend, desktop, data,
  /// devops, systems, game, database, docs, blockchain, scripting.
  final List<String> categories;
  final List<String> extensions;
  final List<String> filenames;
  final List<String> detect;
  final String? detectContains;
  final String? highlight;
  final String? lineComment;
  final LspSpec? lsp;
  final List<String> packages;
  final List<TaskSpec> tasks;
  final List<PrepareSpec> prepare;

  const PluginManifest({
    required this.id,
    required this.name,
    required this.kind,
    String description = '',
    this.descriptionFr,
    this.extends_ = const [],
    this.categories = const [],
    this.extensions = const [],
    this.filenames = const [],
    this.detect = const [],
    this.detectContains,
    this.highlight,
    this.lineComment,
    this.lsp,
    this.packages = const [],
    this.tasks = const [],
    this.prepare = const [],
  }) : descriptionEn = description;

  /// Same plugin with another language server (user override, tests).
  PluginManifest withLsp({required String command, List<String> args = const [], String? install}) => PluginManifest(
    id: id,
    name: name,
    kind: kind,
    description: descriptionEn,
    descriptionFr: descriptionFr,
    extends_: extends_,
    categories: categories,
    extensions: extensions,
    filenames: filenames,
    detect: detect,
    detectContains: detectContains,
    highlight: highlight,
    lineComment: lineComment,
    lsp: LspSpec(command: command, args: args, install: install, initOptions: lsp?.initOptions),
    packages: packages,
    tasks: tasks,
    prepare: prepare,
  );

  static final _idPattern = RegExp(r'^[a-z0-9-]+$');

  /// Throws [FormatException] on an invalid manifest (same rules as the core).
  factory PluginManifest.fromJson(Map<String, dynamic> j) {
    final m = PluginManifest(
      id: j['id'] as String,
      name: j['name'] as String,
      kind: PluginKind.values.byName(j['kind'] as String),
      description: (j['description'] as String?) ?? '',
      descriptionFr: j['description_fr'] as String?,
      extends_: _strings(j['extends']),
      categories: _strings(j['categories']),
      extensions: _strings(j['extensions']),
      filenames: _strings(j['filenames']),
      detect: _strings(j['detect']),
      detectContains: j['detect_contains'] as String?,
      highlight: j['highlight'] as String?,
      lineComment: (j['comment'] as Map<String, dynamic>?)?['line'] as String?,
      lsp: j['lsp'] == null ? null : LspSpec.fromJson(j['lsp'] as Map<String, dynamic>),
      packages: _strings(j['packages']),
      tasks: ((j['tasks'] as List?) ?? const []).map((t) => TaskSpec.fromJson(t as Map<String, dynamic>)).toList(),
      prepare: ((j['prepare'] as List?) ?? const [])
          .map((t) => PrepareSpec.fromJson(t as Map<String, dynamic>))
          .toList(),
    );
    if (!_idPattern.hasMatch(m.id)) throw FormatException('id "${m.id}" must be [a-z0-9-]+');
    if (m.name.trim().isEmpty) throw const FormatException('name is empty');
    if (m.kind == PluginKind.language && m.extensions.isEmpty && m.filenames.isEmpty) {
      throw FormatException('${m.id}: a language plugin needs extensions or filenames');
    }
    final ids = <String>{};
    for (final t in m.tasks) {
      if (!ids.add(t.id)) throw FormatException('${m.id}: duplicate task ${t.id}');
      if (t.scope != 'file' && t.scope != 'project') {
        throw FormatException('${m.id}: task ${t.id} scope must be file|project');
      }
    }
    return m;
  }
}

List<String> _strings(Object? v) => ((v as List?) ?? const []).cast<String>().toList();
