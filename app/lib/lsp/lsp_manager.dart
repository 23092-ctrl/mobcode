import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../linuxenv/linux_env.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart' show shellQuote;
import '../workspace/project_fs.dart';
import '../workspace/projects.dart';
import 'jsonrpc.dart';
import 'lsp_client.dart';
import '../l10n.dart';

/// LSP `languageId` for a file: plugin ids mostly match, a few differ, and
/// JSX/TSX have their own ids.
String lspLanguageId(PluginManifest lang, String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.tsx')) return 'typescriptreact';
  if (lower.endsWith('.jsx')) return 'javascriptreact';
  return switch (lang.id) {
    'shell' => 'shellscript',
    'vue-sfc' => 'vue',
    'svelte-sfc' => 'svelte',
    'terraform' => 'terraform',
    'cpp' => 'cpp',
    'csharp' => 'csharp',
    _ => lang.id,
  };
}

/// File URI for a path in the project's namespace. For remote projects the
/// server runs on the host, so the URI is the host's absolute path.
String fileUri(ProjectFs fs, String path) =>
    fs.isRemote ? Uri(scheme: 'file', path: path).toString() : Uri.file(path).toString();

String? pathFromUri(ProjectFs fs, String uri) {
  final u = Uri.tryParse(uri);
  if (u == null || u.scheme != 'file') return null;
  return fs.isRemote ? u.path : u.toFilePath();
}

class LspStatus {
  final LspState state;
  final String message;

  /// The server command does not exist (exit 127): installing it fixes it.
  final bool notInstalled;
  const LspStatus(this.state, this.message, {this.notInstalled = false});
}

/// Starts and owns one language server per language for a project.
class LspManager {
  final Project project;
  final ProjectFs fs;
  final _clients = <String, Future<LspClient?>>{};
  final _live = <String, LspClient>{};

  /// Per-language status, for the editor's status chip.
  final status = ValueNotifier<Map<String, LspStatus>>({});

  LspManager(this.project, this.fs);

  void _setStatus(String id, LspState s, String msg, {bool notInstalled = false}) =>
      status.value = {...status.value, id: LspStatus(s, msg, notInstalled: notInstalled)};

  LspClient? liveClient(String languagePluginId) => _live[languagePluginId];

  /// Any running server (project-wide symbol search without an open file).
  LspClient? get anyLiveClient => _live.values.firstOrNull;

  /// Client for a language plugin, starting the server on first use. Returns
  /// null when the plugin declares no server or it could not start (the
  /// reason is in [status]).
  Future<LspClient?> clientFor(PluginManifest lang, String samplePath) {
    final spec = lang.lsp;
    if (spec == null) return Future.value(null);
    return _clients.putIfAbsent(lang.id, () => _start(lang, spec, samplePath));
  }

  /// Forget a failed server so the next file open retries (after install).
  void retry(String languagePluginId) {
    _clients.remove(languagePluginId);
    _live.remove(languagePluginId)?.shutdown();
    status.value = {...status.value}..remove(languagePluginId);
  }

  Future<LspClient?> _start(PluginManifest lang, LspSpec spec, String samplePath) async {
    _setStatus(lang.id, LspState.starting, tr('${spec.command} starting…', '${spec.command} démarre…'));
    final rootUri = fileUri(fs, fs.root);
    try {
      final (peer, stderr, kill, exited) = fs is SftpFs
          ? await _startRemote(spec, fs as SftpFs)
          : await _startLocal(spec);
      final client = LspClient(
        peer,
        rootUri: rootUri,
        languageId: lspLanguageId(lang, samplePath),
        killProcess: kill,
        initOptions: await _initOptions(spec),
      );
      stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen(client.addLog);
      unawaited(
        exited.then((code) {
          if (client.state.value == LspState.starting || client.state.value == LspState.ready) {
            final hint = code == 127 ? _notInstalled(spec) : tr('the server stopped (code $code)', 'le serveur s\'est arrêté (code $code)');
            client.error = hint;
            client.state.value = LspState.failed;
            _setStatus(lang.id, LspState.failed, hint, notInstalled: code == 127);
            peer.close(hint);
          }
        }),
      );
      try {
        await client.initialize();
      } catch (e) {
        // stdout often closes before the exit status arrives: give the exit
        // code a moment so "not installed" (127) is reported as such.
        final code = await exited.timeout(const Duration(seconds: 3), onTimeout: () => -1);
        // A wrapper (e.g. the Godot bridge) explains itself on stderr.
        final hint = code == 127
            ? (client.log.isNotEmpty ? '${client.log.last} — ${_notInstalled(spec)}' : _notInstalled(spec))
            : (client.error ?? '$e');
        _setStatus(lang.id, LspState.failed, hint, notInstalled: code == 127);
        return null;
      }
      _live[lang.id] = client;
      _setStatus(lang.id, LspState.ready, spec.command);
      client.state.addListener(() {
        if (client.state.value == LspState.failed || client.state.value == LspState.stopped) {
          _live.remove(lang.id);
          _clients.remove(lang.id);
          if (client.state.value == LspState.failed) {
            _setStatus(lang.id, LspState.failed, client.error ?? tr('stopped', 'arrêté'));
          }
        }
      });
      return client;
    } on ProcessException {
      _setStatus(lang.id, LspState.failed, _notInstalled(spec), notInstalled: true);
      return null;
    } catch (e) {
      _setStatus(lang.id, LspState.failed, '$e');
      return null;
    }
  }

  String? _npmRoot;

  /// [LspSpec.initOptions] with `${npmGlobalRoot}` resolved on the side that
  /// runs the server (e.g. the TypeScript server's fallback tsserver).
  Future<Map<String, dynamic>?> _initOptions(LspSpec spec) async {
    final o = spec.initOptions;
    if (o == null) return null;
    final raw = jsonEncode(o);
    if (!raw.contains(r'${npmGlobalRoot}')) return o;
    _npmRoot ??= (await fs.exec('npm root -g 2>/dev/null')).out.trim().split('\n').last;
    return jsonDecode(raw.replaceAll(r'${npmGlobalRoot}', _npmRoot!)) as Map<String, dynamic>;
  }

  String _notInstalled(LspSpec spec) =>
      tr('${spec.command} not found${fs.isRemote ? ' on the host' : ''}${spec.install == null ? '' : ' — install it: ${spec.install}'}', '${spec.command} introuvable${fs.isRemote ? ' sur l\'hôte' : ''}'
      '${spec.install == null ? '' : ' — installez-le : ${spec.install}'}');

  Future<(JsonRpcPeer, Stream<List<int>>, void Function(), Future<int>)> _startLocal(LspSpec spec) async {
    final linux = LinuxEnv.instance;
    final Process p;
    if (linux.isReady) {
      // Language servers installed in the embedded Linux (pip, npm, apk).
      final inner = ['exec', spec.command, ...spec.args].map(shellQuote).join(' ');
      final w = linux.wrap(inner, cwd: fs.root);
      p = await Process.start(
        w.executable,
        w.arguments,
        environment: w.environment,
        includeParentEnvironment: false,
        workingDirectory: fs.root,
      );
    } else {
      p = await Process.start(spec.command, spec.args, workingDirectory: fs.root);
    }
    final peer = JsonRpcPeer(p.stdout, (bytes) {
      try {
        p.stdin.add(bytes);
      } catch (_) {
        // Pipe closed: the exit handler reports the failure.
      }
    });
    return (peer, p.stderr, () => p.kill(), p.exitCode);
  }

  Future<(JsonRpcPeer, Stream<List<int>>, void Function(), Future<int>)> _startRemote(
    LspSpec spec,
    SftpFs remote,
  ) async {
    // Raw channel (no pty: a pty would mangle the binary-safe stream). A login
    // shell gives the server the user's PATH (~/.cargo/bin, ~/.local/bin, npm -g).
    final inner = ['exec', spec.command, ...spec.args].map(shellQuote).join(' ');
    final cmd = 'cd ${shellQuote(remote.root)} && exec "\${SHELL:-sh}" -lc ${shellQuote(inner)}';
    final SSHSession session = await remote.client.execute(cmd);
    final exit = Completer<int>();
    session.done.then((_) => exit.complete(session.exitCode ?? -1), onError: (_) => exit.complete(-1));
    final peer = JsonRpcPeer(session.stdout, (bytes) => session.stdin.add(Uint8List.fromList(bytes)));
    return (peer, session.stderr.cast<List<int>>(), () => session.close(), exit.future);
  }

  Future<void> dispose() async {
    await Future.wait(_live.values.map((c) => c.shutdown()));
    _live.clear();
    _clients.clear();
  }
}
