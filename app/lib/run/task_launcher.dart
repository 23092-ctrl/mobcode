import '../app_services.dart';
import '../plugins/activation.dart';
import '../settings/global_env.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../workspace/project_fs.dart';
import '../workspace/projects.dart';
import 'runner.dart';
import 'terminal_session.dart';
import '../l10n.dart';

class TaskGroup {
  final PluginManifest plugin;
  final List<TaskSpec> tasks;
  const TaskGroup(this.plugin, this.tasks);
}

/// Prepare steps for [plugin] and the languages it builds on, deduplicated.
List<PrepareSpec> prepareStepsFor(PluginManifest plugin, PluginRegistry registry) {
  final seen = <String>{};
  return [
    // Base languages first (runtime, dependencies), then the framework's own
    // steps (e.g. composer install before Laravel's .env + key:generate).
    for (final m in [for (final e in plugin.extends_) ?registry[e], plugin])
      for (final p in m.prepare)
        if (seen.add(p.run)) p,
  ];
}

/// Wraps [command] with the ready-checks (`check || run`) and project-local
/// tool activation (.venv, node_modules/.bin). Works identically on the phone
/// and on an SSH host since it is plain POSIX sh.
String withPreparation(String command, List<PrepareSpec> steps) {
  final b = StringBuffer();
  for (final s in steps) {
    b.write(
      "{ ${s.check}; } >/dev/null 2>&1 || { printf '\\033[36m▶ %s\\033[0m\\n' ${shellQuote(s.label)}; ${s.run}; } || exit \$?; ",
    );
  }
  b.write('[ -f .venv/bin/activate ] && . .venv/bin/activate; ');
  b.write('[ -d node_modules/.bin ] && export PATH="\$PWD/node_modules/.bin:\$PATH"; ');
  b.write(command);
  return b.toString();
}

/// Decides where tasks run and starts them in a [TerminalSession].
class TaskLauncher {
  final Project project;
  final ProjectFs fs;
  TaskLauncher(this.project, this.fs);

  PluginRegistry get _registry => AppServices.instance.registry;

  /// Tasks offered for the project: detected frameworks/languages first, then
  /// the open file's language, then every deploy target.
  Future<List<TaskGroup>> available(String? openFile) async {
    final seen = <String>{};
    final groups = <TaskGroup>[];
    void addPlugin(PluginManifest? m) {
      if (m == null || m.tasks.isEmpty || !seen.add(m.id)) return;
      groups.add(TaskGroup(m, m.tasks));
    }

    if (!fs.isRemote) {
      for (final m in await _registry.detectProject(fs.root)) {
        addPlugin(m);
      }
    } else {
      for (final m in await _detectRemote()) {
        addPlugin(m);
      }
    }
    if (openFile != null) addPlugin(_registry.languageFor(openFile));
    // Activated tools / deploy targets, and deploy targets the project uses.
    final active = PluginActivation.instance.active.value;
    final names = fs.isRemote ? {for (final e in await fs.list(fs.root)) e.name: e.isDir} : null;
    for (final m in _registry.all.where(isOnDemand)) {
      if (active.contains(m.id) || (m.kind == PluginKind.deploy && await _deployDetected(m, names))) addPlugin(m);
    }
    return groups;
  }

  Future<bool> _deployDetected(PluginManifest m, Map<String, bool>? remoteNames) async {
    for (final marker in m.detect) {
      if (remoteNames != null) {
        final dir = marker.endsWith('/');
        final name = dir ? marker.substring(0, marker.length - 1) : marker;
        if (name.contains('/')) continue;
        if (marker.startsWith('*.') ? remoteNames.keys.any((n) => n.endsWith(marker.substring(1))) : remoteNames[name] == dir) {
          return true;
        }
      } else if (await PluginRegistry.markerMatches(fs.root, marker, m.detectContains)) {
        return true;
      }
    }
    return false;
  }

  /// Remote detection from the root listing (marker files only; contents are
  /// read for `detect_contains`).
  Future<List<PluginManifest>> _detectRemote() async {
    final names = {for (final e in await fs.list(fs.root)) e.name: e};
    final found = <PluginManifest>[];
    for (final m in _registry.all) {
      if (m.kind == PluginKind.deploy || m.detect.isEmpty) continue;
      for (final marker in m.detect) {
        bool ok;
        if (marker.endsWith('/')) {
          ok = names[marker.substring(0, marker.length - 1)]?.isDir ?? false;
        } else if (marker.startsWith('*.')) {
          ok = names.keys.any((n) => n.endsWith(marker.substring(1)));
        } else if (marker.contains('/')) {
          ok = false; // nested markers need a stat; skipped remotely for speed
        } else {
          final e = names[marker];
          ok = e != null && !e.isDir;
          if (ok && m.detectContains != null) {
            try {
              ok = (await fs.read(e.path)).contains(m.detectContains!);
            } catch (_) {
              ok = false;
            }
          }
        }
        if (ok) {
          found.add(m);
          break;
        }
      }
    }
    found.sort((a, b) => (a.kind == PluginKind.framework ? 0 : 1) - (b.kind == PluginKind.framework ? 0 : 1));
    return found;
  }

  /// Where a task will run, or an error message if it cannot run here.
  ({bool remote, String? error}) placement(TaskSpec t) {
    final canLocal = !project.isRemote;
    final canRemote = project.hasRemote;
    switch (t.target) {
      case RunTarget.local:
        return canLocal
            ? (remote: false, error: null)
            : (remote: false, error: tr('Local task impossible: remote-only project', 'Tâche locale impossible : projet uniquement distant'));
      case RunTarget.remote:
        return canRemote
            ? (remote: true, error: null)
            : (remote: true, error: tr('Heavy task: link an SSH host to the project (⋮ menu → Remote host)', 'Tâche lourde : associez un hôte SSH au projet (menu ⋮ → Hôte distant)'));
      case RunTarget.auto:
        return (remote: !canLocal, error: null);
    }
  }

  /// Global variables (Settings) then `KEY=VALUE` lines from `.mobcode/env`
  /// (deploy settings like DEPLOY_HOST), the project winning.
  Future<Map<String, String>> _projectEnv() async {
    final env = await GlobalEnv.load();
    try {
      env.addAll(parseEnvFile(await fs.read(fs.ctx.join(fs.root, '.mobcode', 'env'))));
    } catch (_) {
      // No project env file.
    }
    return env;
  }

  /// Resolve the command (throws [ArgumentError] with a readable message).
  ResolvedTask resolve(String pluginId, TaskSpec t, String? openFile, {required bool remote}) {
    final workspace = remote && !fs.isRemote ? (project.remotePath ?? fs.root) : fs.root;
    String? file = openFile;
    if (file != null && remote && !fs.isRemote) {
      // Local file, remote run: the task's cwd is the remote project dir, so
      // a relative path is correct and avoids quoting a `~` that would then
      // never be expanded.
      file = fs.relative(file);
    }
    return resolveTask(pluginId, t, workspace, file);
  }

  Future<TerminalSession> start(ResolvedTask task, {required bool remote}) async {
    final session = TerminalSession(task.spec.label)..cwd = task.cwd;
    final env = await _projectEnv();
    try {
      if (remote) {
        final profile = await AppServices.instance.ssh.get(project.sshProfileId!);
        if (profile == null) throw StateError(tr('SSH profile not found', 'Profil SSH introuvable'));
        final exports = env.entries.map((e) => 'export ${e.key}=${shellQuote(e.value)};').join(' ');
        final proc = await RemoteProcess.start(
          store: AppServices.instance.ssh,
          profile: profile,
          remotePath: task.cwd,
          command: '$exports ${task.command}',
        );
        session.attach(proc, banner: '[${profile.label}] \$ ${task.command}');
      } else {
        final proc = LocalProcess.start(command: task.command, cwd: task.cwd, env: env);
        session.attach(proc, banner: '[${proc.where}] \$ ${task.command}');
      }
    } catch (e) {
      session.fail(e);
    }
    return session;
  }

  /// Interactive shell, remote if the project lives remotely (or [remote]).
  Future<TerminalSession> shell({bool remote = false}) async {
    final useRemote = remote || project.isRemote;
    final session = TerminalSession(useRemote ? 'SSH' : 'Shell');
    try {
      if (useRemote) {
        final profile = await AppServices.instance.ssh.get(project.sshProfileId!);
        if (profile == null) throw StateError(tr('SSH profile not found', 'Profil SSH introuvable'));
        session.attach(
          await RemoteProcess.start(store: AppServices.instance.ssh, profile: profile, remotePath: project.remotePath!),
        );
      } else {
        session.attach(LocalProcess.start(cwd: fs.root));
      }
    } catch (e) {
      session.fail(e);
    }
    return session;
  }
}
