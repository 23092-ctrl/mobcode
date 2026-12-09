import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../l10n.dart';

enum LinuxEnvState { unsupported, notInstalled, installing, ready, failed }

/// A command ready to spawn: proot + its environment around the user command.
class WrappedCommand {
  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  const WrappedCommand(this.executable, this.arguments, this.environment);
}

/// Embedded Linux (Alpine + proot), so python, node, git, compilers and
/// language servers run on the phone without root.
///
/// proot ships inside the APK as native libraries (the only executable
/// location an Android 10+ app owns); the Alpine rootfs is downloaded once,
/// verified against a pinned SHA-256, and extracted in the app's files dir.
class LinuxEnv extends ChangeNotifier {
  LinuxEnv._();
  static final instance = LinuxEnv._();

  static const alpineVersion = '3.24.2';
  static const _rootfsUrl =
      'https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/alpine-minirootfs-$alpineVersion-aarch64.tar.gz';
  static const _rootfsSha256 = '9bf70a7f18ea44094cbb5f70c58f9af129c8214745743db0e68e5502cc2ce773';

  static const _channel = MethodChannel('mobcode/platform');

  /// Bumped when [_configure] changes, so existing installs get the new
  /// configuration on next start without reinstalling Linux.
  static const configVersion = 4;

  LinuxEnvState state = LinuxEnvState.notInstalled;
  String? error;

  /// 0..1 during download, null when indeterminate.
  double? progress;
  String step = '';

  late String _nativeLibDir;
  late String _base; // <files>/linux
  late String _projectsRoot; // bound into the rootfs at the same path

  String get rootfs => p.join(_base, 'alpine');
  String get _tmp => p.join(_base, 'tmp');
  String get _marker => p.join(rootfs, '.mobcode-ready');
  bool get isReady => state == LinuxEnvState.ready;

  Future<void> init({required String projectsRoot}) async {
    _projectsRoot = projectsRoot;
    if (!Platform.isAndroid) {
      state = LinuxEnvState.unsupported;
      error = tr('Available on Android only', 'Disponible sur Android uniquement');
      return;
    }
    try {
      final env = (await _channel.invokeMapMethod<String, Object?>('environment'))!;
      _nativeLibDir = env['nativeLibraryDir'] as String;
      final abi = env['abi'] as String;
      if (abi != 'arm64-v8a') {
        state = LinuxEnvState.unsupported;
        error = tr('Architecture $abi not supported (arm64 required)', 'Architecture $abi non prise en charge (arm64 requis)');
        return;
      }
      if (!File(p.join(_nativeLibDir, 'libproot.so')).existsSync()) {
        state = LinuxEnvState.unsupported;
        error = tr('proot runtime missing from this app build', 'Runtime proot absent de cette version de l\'app');
        return;
      }
      _base = p.join((await getApplicationSupportDirectory()).path, 'linux');
      state = File(_marker).existsSync() ? LinuxEnvState.ready : LinuxEnvState.notInstalled;
      if (state == LinuxEnvState.ready && _installedConfigVersion() < configVersion) await _configure();
    } catch (e) {
      state = LinuxEnvState.unsupported;
      error = '$e';
    }
    notifyListeners();
  }

  void _set(LinuxEnvState s, {String? stepText, double? prog, String? err}) {
    state = s;
    if (stepText != null) step = stepText;
    progress = prog;
    error = err;
    notifyListeners();
  }

  /// Downloads, verifies and extracts Alpine, then configures DNS and the
  /// shell profile. Safe to call again after a failure.
  Future<void> install() async {
    if (state == LinuxEnvState.installing || state == LinuxEnvState.unsupported) return;
    final archive = File(p.join(_base, 'rootfs.tar.gz'));
    try {
      await Directory(_tmp).create(recursive: true);
      _set(LinuxEnvState.installing, stepText: tr('Downloading Alpine Linux $alpineVersion…', 'Téléchargement d\'Alpine Linux $alpineVersion…'), prog: 0);
      await _download(Uri.parse(_rootfsUrl), archive);

      _set(LinuxEnvState.installing, stepText: tr('Checking integrity…', 'Vérification de l\'intégrité…'));
      final digest = await sha256.bind(archive.openRead()).first;
      if (digest.toString() != _rootfsSha256) {
        throw StateError(tr('Archive corrupt or tampered with (unexpected SHA-256) — try again', 'Archive corrompue ou altérée (SHA-256 inattendu) — réessayez'));
      }

      _set(LinuxEnvState.installing, stepText: tr('Extracting…', 'Extraction…'));
      final dir = Directory(rootfs);
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final tar = await Process.run('/system/bin/tar', ['-xzf', archive.path, '-C', rootfs]);
      if (tar.exitCode != 0) throw StateError(tr('Extraction failed: ${tar.stderr}', 'Extraction échouée : ${tar.stderr}'));

      _set(LinuxEnvState.installing, stepText: tr('Configuring…', 'Configuration…'));
      await _configure();

      _set(LinuxEnvState.installing, stepText: tr('Checking the environment…', 'Vérification de l\'environnement…'));
      final probe = await run('cat /etc/alpine-release && apk --version');
      if (probe.exitCode != 0) {
        throw StateError(tr('Linux failed to start: ${probe.stderr}${probe.stdout}', 'Le lancement de Linux a échoué : ${probe.stderr}${probe.stdout}').trim());
      }
      await File(_marker).writeAsString(alpineVersion);
      _set(LinuxEnvState.ready, stepText: tr('Alpine ${(probe.stdout as String).split('\n').first.trim()} ready', 'Alpine ${(probe.stdout as String).split('\n').first.trim()} prêt'));
    } catch (e) {
      _set(LinuxEnvState.failed, err: '$e');
    } finally {
      if (await archive.exists()) await archive.delete();
    }
  }

  Future<void> _download(Uri url, File dest) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(url);
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
      final total = res.contentLength;
      var received = 0;
      final sink = dest.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress = received / total;
          notifyListeners();
        }
      }
      await sink.close();
    } on SocketException catch (e) {
      throw StateError(tr('No Internet connection (${e.message})', 'Pas de connexion Internet (${e.message})'));
    } finally {
      client.close();
    }
  }

  int _installedConfigVersion() {
    try {
      return int.parse(File(p.join(rootfs, 'etc/mobcode/version')).readAsStringSync().trim());
    } catch (_) {
      return 0;
    }
  }

  Future<void> _configure() async {
    await Directory(p.join(rootfs, 'etc/mobcode')).create(recursive: true);
    // Android forbids netlink sockets to apps, so Node's os.networkInterfaces()
    // throws (uv_interface_addresses, EACCES). Vite, webpack-dev-server, Next…
    // call it to print LAN URLs and crash on start: degrade to loopback.
    await File(p.join(rootfs, 'etc/mobcode/node-android.cjs')).writeAsString(r'''
'use strict';
const os = require('os');
const original = os.networkInterfaces;
os.networkInterfaces = function networkInterfaces() {
  try {
    return original.call(os);
  } catch (_) {
    return {
      lo: [{ address: '127.0.0.1', netmask: '255.0.0.0', family: 'IPv4', mac: '00:00:00:00:00:00', internal: true, cidr: '127.0.0.1/8' }],
    };
  }
};
// /proc/stat is off-limits to Android apps, so os.cpus() is empty. Tools
// size worker pools with os.cpus().length (0 workers = npm and bundlers can
// stall): report the real parallelism (sched_getaffinity) instead.
const originalCpus = os.cpus;
os.cpus = function cpus() {
  const list = originalCpus.call(os);
  if (list && list.length) return list;
  const n = typeof os.availableParallelism === 'function' ? os.availableParallelism() : 4;
  return Array.from({ length: Math.max(1, n) }, () => ({
    model: 'cpu', speed: 0, times: { user: 0, nice: 0, sys: 0, idle: 0, irq: 0 },
  }));
};
''');
    // npm defaults tuned for a phone: no audit/fund/update round-trips.
    await File(p.join(rootfs, 'etc/npmrc')).writeAsString(
      'update-notifier=false\nfund=false\naudit=false\nprogress=false\n'
      'fetch-retries=4\nfetch-timeout=120000\nmaxsockets=8\n',
    );
    // musl reads /etc/resolv.conf, which Android does not provide.
    await File(p.join(rootfs, 'etc/resolv.conf')).writeAsString('nameserver 1.1.1.1\nnameserver 8.8.8.8\n');
    await File(p.join(rootfs, 'etc/hosts')).writeAsString('127.0.0.1 localhost\n::1 localhost\n');
    await File(p.join(rootfs, 'etc/profile.d/mobcode.sh')).writeAsString(r'''
export PS1='\[\e[32m\]\w\[\e[0m\] $ '
export LANG=C.UTF-8
export PIP_BREAK_SYSTEM_PACKAGES=1
export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/go/bin:$HOME/.cargo/bin:$PATH"
export NPM_CONFIG_PREFIX="$HOME/.npm-global"
export NODE_OPTIONS="--require /etc/mobcode/node-android.cjs --dns-result-order=ipv4first ${NODE_OPTIONS:-}"
export npm_config_globalconfig=/etc/npmrc
export PIP_DISABLE_PIP_VERSION_CHECK=1
''');
    // clangd parses C++ like Run compiles it (C++20), otherwise modern code
    // compiles fine but shows bogus errors in the editor.
    await Directory(p.join(rootfs, 'root/.config/clangd')).create(recursive: true);
    await File(p.join(rootfs, 'root/.config/clangd/config.yaml')).writeAsString(r'''
If:
  PathMatch: .*\.(cpp|cc|cxx|c\+\+|hpp|hh|hxx|ipp|tpp)
CompileFlags:
  Add: [-std=c++20]
''');
    await File(p.join(rootfs, 'etc/mobcode/version')).writeAsString('$configVersion');
    await Directory(p.join(rootfs, 'root')).create(recursive: true);
  }

  /// proot invocation running [command] with `sh -lc` in [cwd].
  WrappedCommand wrap(String? command, {required String cwd, Map<String, String> env = const {}}) {
    final args = <String>[
      '--kill-on-exit',
      '--link2symlink',
      '-0',
      '-r', rootfs,
      '-b', '/dev',
      '-b', '/proc',
      '-b', '/sys',
      '-b', '/dev/urandom:/dev/random',
      // Projects keep the same absolute path inside Linux, so paths shown by
      // the editor, compilers and LSP diagnostics all match.
      '-b', _projectsRoot,
      '-w', cwd,
      '/bin/sh',
      '-l',
      if (command != null) ...['-c', command],
    ];
    return WrappedCommand(p.join(_nativeLibDir, 'libproot.so'), args, {
      'LD_LIBRARY_PATH': _nativeLibDir,
      'PROOT_LOADER': p.join(_nativeLibDir, 'libproot-loader.so'),
      'PROOT_TMP_DIR': _tmp,
      'HOME': '/root',
      'USER': 'root',
      'TERM': 'xterm-256color',
      'LANG': 'C.UTF-8',
      'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
      'TMPDIR': '/tmp',
      ...env,
    });
  }

  /// Runs a command to completion inside Linux (probes, apk queries, git).
  Future<ProcessResult> run(String command, {String? cwd}) {
    final w = wrap(command, cwd: cwd ?? '/root');
    return Process.run(w.executable, w.arguments, environment: w.environment, includeParentEnvironment: false);
  }

  /// Names of all installed Alpine packages (one call for the whole store).
  /// Shell test for one package spec: `cmd:x` (an apk "provides", used for
  /// version-named packages like clang22-extra-tools) is satisfied when the
  /// command exists; a plain name when apk reports it installed.
  static String _isInstalled(String pkg) =>
      pkg.startsWith('cmd:') ? 'command -v ${pkg.substring(4)} >/dev/null 2>&1' : 'apk info -e $pkg >/dev/null 2>&1';

  /// Installed Alpine packages, plus the `cmd:x` specs among [provides] whose
  /// command exists (one call for the whole store).
  Future<Set<String>> installedPackages({Iterable<String> provides = const []}) async {
    if (!isReady) return const {};
    final cmds = provides.where((p) => p.startsWith('cmd:')).toSet();
    final script = StringBuffer('apk info 2>/dev/null; ');
    for (final c in cmds) {
      script.write('${_isInstalled(c)} && echo $c; ');
    }
    final r = await run(script.toString());
    return {
      for (final l in (r.stdout as String).split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    };
  }

  /// Which of [packages] are not installed yet (apk names or `cmd:x`).
  Future<List<String>> missingPackages(List<String> packages) async {
    if (packages.isEmpty || !isReady) return const [];
    final script = packages.map((p) => '${_isInstalled(p)} || echo $p').join('; ');
    final r = await run(script);
    return [
      for (final line in (r.stdout as String).split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
  }

  /// Removes the environment (all installed packages and files in /root).
  Future<void> uninstall() async {
    final dir = Directory(_base);
    // Linux files may be read-only (proot -0 keeps modes): make them writable.
    if (await dir.exists()) {
      await Process.run('/system/bin/chmod', ['-R', 'u+rwx', dir.path]);
      await dir.delete(recursive: true);
    }
    _set(LinuxEnvState.notInstalled, stepText: '');
  }

  Future<int> diskUsageBytes() async {
    final r = await Process.run('/system/bin/du', ['-sk', _base]);
    return (int.tryParse((r.stdout as String).split(RegExp(r'\s')).first) ?? 0) * 1024;
  }
}
