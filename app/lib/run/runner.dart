import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_pty/flutter_pty.dart';

import '../linuxenv/linux_env.dart';

import 'ssh_profiles.dart';

/// A running command attached to a terminal, local or remote.
abstract class RunningProcess {
  Stream<Uint8List> get output;
  void write(String data);
  void resize(int cols, int rows);
  Future<int> get exitCode;
  void kill();
  String get where;
}

/// Local process in a pseudo-terminal (`/system/bin/sh` on Android).
class LocalProcess implements RunningProcess {
  final Pty _pty;
  final bool linux;
  LocalProcess._(this._pty, {this.linux = false});

  static String get defaultShell =>
      Platform.isAndroid ? '/system/bin/sh' : (Platform.environment['SHELL'] ?? '/bin/sh');

  /// `command == null` opens an interactive shell.
  factory LocalProcess.start({
    String? command,
    required String cwd,
    Map<String, String> env = const {},
    int cols = 80,
    int rows = 24,
  }) {
    final linux = LinuxEnv.instance;
    if (linux.isReady) {
      // Embedded Linux: python, node, git… resolve inside Alpine.
      final w = linux.wrap(command, cwd: cwd, env: env);
      return LocalProcess._(
        Pty.start(
          w.executable,
          arguments: w.arguments,
          workingDirectory: cwd,
          environment: w.environment,
          columns: cols,
          rows: rows,
        ),
        linux: true,
      );
    }
    final environment = {
      ...Platform.environment,
      'TERM': 'xterm-256color',
      if (Platform.isAndroid) 'HOME': cwd,
      ...env,
    };
    final pty = Pty.start(
      defaultShell,
      arguments: command == null ? const [] : ['-c', command],
      workingDirectory: cwd,
      environment: environment,
      columns: cols,
      rows: rows,
    );
    return LocalProcess._(pty);
  }

  @override
  Stream<Uint8List> get output => _pty.output;
  @override
  void write(String data) => _pty.write(Uint8List.fromList(utf8.encode(data)));
  @override
  void resize(int cols, int rows) => _pty.resize(rows, cols);
  @override
  Future<int> get exitCode => _pty.exitCode;
  @override
  void kill() => _pty.kill();
  @override
  String get where => linux ? 'linux' : 'local';
}

/// Remote command over SSH with a pty, run inside the remote project path.
class RemoteProcess implements RunningProcess {
  final SSHClient _client;
  final SSHSession _session;
  final String _label;
  final _out = StreamController<Uint8List>();
  final _exit = Completer<int>();

  RemoteProcess._(this._client, this._session, this._label) {
    var open = 2;
    void done() {
      if (--open == 0) _out.close();
    }

    _session.stdout.listen(_out.add, onDone: done, onError: (_) => done());
    _session.stderr.listen(_out.add, onDone: done, onError: (_) => done());
    _session.done.then(
      (_) {
        if (!_exit.isCompleted) _exit.complete(_session.exitCode ?? -1);
        _client.close();
      },
      onError: (Object e) {
        if (!_exit.isCompleted) _exit.complete(-1);
        _client.close();
      },
    );
  }

  /// `command == null` opens an interactive login shell in [remotePath].
  static Future<RemoteProcess> start({
    required SshProfileStore store,
    required SshProfile profile,
    required String remotePath,
    String? command,
    int cols = 80,
    int rows = 24,
  }) async {
    final client = await store.connect(profile);
    return startWithClient(client, profile.label, remotePath: remotePath, command: command, cols: cols, rows: rows);
  }

  /// Runs on an already-authenticated client, which this process then owns
  /// (closed when the command ends).
  static Future<RemoteProcess> startWithClient(
    SSHClient client,
    String label, {
    required String remotePath,
    String? command,
    int cols = 80,
    int rows = 24,
  }) async {
    final cd = 'cd ${remotePathArg(remotePath)}';
    final session = await client.execute(
      command == null ? '$cd && exec "\$SHELL" -l' : '$cd && $command',
      pty: SSHPtyConfig(width: cols, height: rows),
    );
    return RemoteProcess._(client, session, label);
  }

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  /// Quote a remote path but keep a leading `~` expandable (`cd '~/app'`
  /// would look for a directory literally named `~`).
  static String remotePathArg(String path) {
    if (path == '~') return r'"$HOME"';
    if (path.startsWith('~/')) return '"\$HOME"/${_q(path.substring(2))}';
    return _q(path);
  }

  @override
  Stream<Uint8List> get output => _out.stream;
  @override
  void write(String data) => _session.stdin.add(Uint8List.fromList(utf8.encode(data)));
  @override
  void resize(int cols, int rows) => _session.resizeTerminal(cols, rows);
  @override
  Future<int> get exitCode => _exit.future;
  @override
  void kill() {
    _session.kill(SSHSignal.TERM);
    _session.close();
  }

  @override
  String get where => _label;
}
