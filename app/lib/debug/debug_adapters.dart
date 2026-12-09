import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../linuxenv/linux_env.dart';
import '../plugins/registry.dart' show shellQuote;
import '../workspace/project_fs.dart';
import 'dap_client.dart';
import '../l10n.dart';

/// How to debug one kind of program.
class DebugTarget {
  final String label;
  final String adapterId;

  /// Shell command running the DAP adapter on stdio.
  final String adapter;

  /// Builds a debuggable program and prints `MOBCODE_PROGRAM=<path>` (null:
  /// nothing to build, e.g. Python).
  final String? build;

  /// Installs what the adapter needs (run before, idempotent).
  final String setup;

  /// Launch arguments, given the program path (or the file for scripts).
  final Map<String, dynamic> Function(String program, String cwd) launch;

  /// The adapter is a TCP server on this port instead of stdio (js-debug).
  final int? tcpPort;

  const DebugTarget({
    this.tcpPort,
    required this.label,
    required this.adapterId,
    required this.adapter,
    required this.setup,
    required this.launch,
    this.build,
  });
}

const _programMarker = 'MOBCODE_PROGRAM=';

// vscode-js-debug standalone DAP server (pinned: the launch protocol is stable).
const _jsDebugTag = 'v1.140.0';
const _jsDebug = 'js-debug-dap-$_jsDebugTag';

/// Program path printed by a [DebugTarget.build] command.
String? programFromBuildOutput(String out) {
  for (final l in out.split('\n').reversed) {
    final i = l.indexOf(_programMarker);
    if (i >= 0) return l.substring(i + _programMarker.length).trim();
  }
  return null;
}

String _q(String s) => shellQuote(s);

/// C/C++ program with debug info: the CMake project's executable when there
/// is a CMakeLists.txt, otherwise the open file alone.
String _cBuild(String compiler, String std, String file, String stem) =>
    'if [ -f CMakeLists.txt ]; then '
    'cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON >/dev/null || exit \$?; '
    'cmake --build build -j"\$(nproc)" || exit \$?; '
    "exe=\$(find build -maxdepth 3 -type f -perm -100 ! -path '*CMakeFiles*' ! -name '*.so*' ! -name '*test*'); "
    'pick=\$(echo "\$exe" | grep -m1 "/\$(basename "\$PWD")\$" || echo "\$exe" | head -n1); '
    'echo "$_programMarker\$PWD/\$pick"; '
    'else mkdir -p /tmp/mobcode-debug && $compiler $std -g -O0 -Wall ${_q(file)} -o /tmp/mobcode-debug/${_q(stem)} '
    '&& echo "$_programMarker/tmp/mobcode-debug/$stem"; fi';

const _gdbSetup = 'command -v gdb >/dev/null || apk add --no-cache gdb';

Map<String, dynamic> _gdbLaunch(String program, String cwd) => {
  'program': program,
  'cwd': cwd,
  'stopAtBeginningOfMainSubprogram': false,
};

/// The debugger for a file of [languageId], or null when none is wired.
DebugTarget? debugTargetFor(String? languageId, String file) {
  final name = file.split('/').last;
  final stem = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  switch (languageId) {
    case 'c':
      return DebugTarget(
        label: 'GDB (C)',
        adapterId: 'gdb',
        adapter: 'exec gdb -q -i dap',
        setup: '$_gdbSetup; command -v cc >/dev/null || apk add --no-cache build-base',
        build: _cBuild('cc', '-std=c17', file, stem),
        launch: _gdbLaunch,
      );
    case 'cpp':
      return DebugTarget(
        label: 'GDB (C++)',
        adapterId: 'gdb',
        adapter: 'exec gdb -q -i dap',
        setup: '$_gdbSetup; command -v c++ >/dev/null || apk add --no-cache build-base',
        build: _cBuild('c++', '-std=c++20', file, stem),
        launch: _gdbLaunch,
      );
    case 'fortran':
      return DebugTarget(
        label: 'GDB (Fortran)',
        adapterId: 'gdb',
        adapter: 'exec gdb -q -i dap',
        setup: '$_gdbSetup; command -v gfortran >/dev/null || apk add --no-cache gfortran',
        build: 'mkdir -p /tmp/mobcode-debug && gfortran -g -O0 -fcheck=all ${_q(file)} -o /tmp/mobcode-debug/${_q(stem)} '
            '&& echo "$_programMarker/tmp/mobcode-debug/$stem"',
        launch: _gdbLaunch,
      );
    case 'rust':
      return DebugTarget(
        label: 'GDB (Rust)',
        adapterId: 'gdb',
        adapter: 'exec gdb -q -i dap',
        setup: _gdbSetup,
        build:
            'cargo build || exit \$?; '
            'n=\$(sed -n \'s/^name *= *"\\(.*\\)"/\\1/p\' Cargo.toml | head -n1); '
            'echo "$_programMarker\$PWD/target/debug/\$n"',
        launch: _gdbLaunch,
      );
    case 'javascript':
    case 'typescript':
      final port = 18000 + DateTime.now().millisecond * 10 % 2000;
      final ts = languageId == 'typescript';
      return DebugTarget(
        label: ts ? 'js-debug (TypeScript)' : 'js-debug (Node.js)',
        adapterId: 'pwa-node',
        tcpPort: port,
        adapter: 'exec node "\$HOME/.local/share/mobcode/$_jsDebug/js-debug/src/dapDebugServer.js" $port 127.0.0.1',
        setup:
            '{ command -v node >/dev/null || apk add --no-cache nodejs npm; } && '
            '{ command -v curl >/dev/null || apk add --no-cache curl; } && '
            'd="\$HOME/.local/share/mobcode/$_jsDebug"; [ -f "\$d/js-debug/src/dapDebugServer.js" ] || '
            '{ mkdir -p "\$d" && curl -fsSL https://github.com/microsoft/vscode-js-debug/releases/download/$_jsDebugTag/$_jsDebug.tar.gz '
            '| tar xz -C "\$d"; }${ts ? ' && { [ -x node_modules/.bin/tsx ] || command -v tsx >/dev/null || npm i -g tsx; }' : ''}',
        launch: (program, cwd) => {
          'type': 'pwa-node',
          'request': 'launch',
          'name': 'MobCode',
          'program': program,
          'cwd': cwd,
          'console': 'internalConsole',
          'outputCapture': 'std',
          'skipFiles': ['<node_internals>/**'],
          if (ts) 'runtimeExecutable': 'tsx',
        },
      );
    case 'python':
    case 'gdscript':
      if (languageId == 'gdscript') return null;
      return DebugTarget(
        label: 'debugpy (Python)',
        adapterId: 'debugpy',
        adapter: 'PY=python3; [ -x .venv/bin/python ] && PY=.venv/bin/python; exec "\$PY" -m debugpy.adapter',
        setup:
            '{ command -v python3 >/dev/null && python3 -m pip --version >/dev/null 2>&1; } || '
            'apk add --no-cache python3 py3-pip; '
            'PY=python3; [ -x .venv/bin/python ] && PY=.venv/bin/python; '
            '"\$PY" -c "import debugpy" 2>/dev/null || "\$PY" -m pip install -q debugpy '
            '|| "\$PY" -m pip install -q --break-system-packages debugpy',
        launch: (program, cwd) => {
          'type': 'python',
          'request': 'launch',
          'program': program,
          'cwd': cwd,
          'console': 'internalConsole',
          'justMyCode': true,
          'redirectOutput': true,
        },
      );
  }
  return null;
}

/// Starts [command] (a DAP adapter on stdio) where the project lives: the
/// embedded Linux for local projects, the SSH host for remote ones.
Future<(DapPeer, Stream<List<int>>, void Function())> startAdapter(ProjectFs fs, String command) async {
  if (fs is SftpFs) {
    final cmd = 'cd ${_q(fs.root)} && exec "\${SHELL:-sh}" -lc ${_q(command)}';
    final session = await fs.client.execute(cmd);
    final controller = StreamController<List<int>>();
    controller.stream.listen((b) => session.stdin.add(Uint8List.fromList(b)));
    return (DapPeer(session.stdout, controller.sink), session.stderr.cast<List<int>>(), () => session.close());
  }
  final linux = LinuxEnv.instance;
  final Process p;
  if (linux.isReady) {
    final w = linux.wrap(command, cwd: fs.root);
    p = await Process.start(
      w.executable,
      w.arguments,
      environment: w.environment,
      includeParentEnvironment: false,
      workingDirectory: fs.root,
    );
  } else {
    p = await Process.start('sh', ['-c', command], workingDirectory: fs.root);
  }
  return (DapPeer(p.stdout, p.stdin), p.stderr, () => p.kill());
}

/// Starts a DAP adapter that listens on TCP [port] and returns the first
/// connection, a way to open more (child sessions) and a kill switch.
Future<(DapPeer, Future<DapPeer> Function(), void Function())> startTcpAdapter(
  ProjectFs fs,
  String command,
  int port,
) async {
  void Function() kill;
  Future<DapPeer> Function() connect;
  if (fs is SftpFs) {
    final cmd = 'cd ${_q(fs.root)} && exec "\${SHELL:-sh}" -lc ${_q(command)}';
    final server = await fs.client.execute(cmd);
    kill = server.close;
    connect = () async {
      final ch = await fs.client.forwardLocal('127.0.0.1', port);
      final out = StreamController<List<int>>();
      out.stream.listen((b) => ch.sink.add(Uint8List.fromList(b)), onDone: ch.sink.close);
      return DapPeer(ch.stream, out.sink);
    };
  } else {
    final linux = LinuxEnv.instance;
    final Process p;
    if (linux.isReady) {
      final w = linux.wrap(command, cwd: fs.root);
      p = await Process.start(w.executable, w.arguments, environment: w.environment, includeParentEnvironment: false, workingDirectory: fs.root);
    } else {
      p = await Process.start('sh', ['-c', command], workingDirectory: fs.root);
    }
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    kill = p.kill;
    connect = () async {
      final sock = await Socket.connect('127.0.0.1', port);
      return DapPeer(sock, sock);
    };
  }
  // The server needs a moment to listen.
  Object? last;
  for (var i = 0; i < 50; i++) {
    try {
      return (await connect(), connect, kill);
    } catch (e) {
      last = e;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
  kill();
  throw DapError(tr('The debugger did not start: $last', 'Le débogueur n\'a pas démarré : $last'));
}
