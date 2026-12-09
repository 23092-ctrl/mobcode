import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;

import '../core/native_core.dart';
import '../linuxenv/linux_env.dart';
import '../l10n.dart';

class ExecResult {
  final int code;
  final String out;
  const ExecResult(this.code, this.out);
  bool get ok => code == 0;
}

class FsEntry {
  final String path; // absolute in the fs namespace
  final String name;
  final bool isDir;
  final int size;
  const FsEntry(this.path, this.name, this.isDir, this.size);
}

/// Files larger than this open read-only with a warning instead of loading
/// everything into the editor (protects the phone from 200 MB logs).
const maxEditableBytes = 8 * 1024 * 1024;

class FileTooLarge implements Exception {
  final String path;
  final int size;
  FileTooLarge(this.path, this.size);
  @override
  String toString() => tr('File too large (${(size / 1024 / 1024).toStringAsFixed(1)} MB): $path', 'Fichier trop volumineux (${(size / 1024 / 1024).toStringAsFixed(1)} Mo) : $path');
}

/// Project files, either on the phone or on a remote host (SFTP), so the same
/// editor works on a small local project and on a huge server-side monorepo.
abstract class ProjectFs {
  String get root;
  bool get isRemote;
  p.Context get ctx;

  Future<List<FsEntry>> list(String dir);
  Future<String> read(String path);

  /// Raw bytes (binary viewer, file type sniffing), at most [max] bytes.
  Future<Uint8List> readBytes(String path, {int max = 4 * 1024 * 1024});

  /// File size in bytes.
  Future<int> size(String path);

  /// Writes raw bytes (imported images, archives, binaries).
  Future<void> writeBytes(String path, Stream<List<int>> bytes);
  Future<void> write(String path, String content);
  Future<void> createDir(String path);
  Future<void> delete(String path, {required bool isDir});
  Future<void> rename(String from, String to);
  Future<SearchResults> search(String query, {bool regex = false, bool caseSensitive = false});
  Future<List<String>> quickOpen(String query);
  Future<void> close() async {}

  /// Runs a shell command in the project root (git, toolchain probes).
  /// Exit code 127 means the command does not exist on that side.
  Future<ExecResult> exec(String command);

  String relative(String path) => ctx.relative(path, from: root);

  static List<FsEntry> sortEntries(List<FsEntry> e) =>
      e..sort((a, b) => a.isDir != b.isDir ? (a.isDir ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

class LocalFs extends ProjectFs {
  @override
  final String root;
  LocalFs(this.root);

  @override
  bool get isRemote => false;
  @override
  p.Context get ctx => p.context;

  @override
  Future<List<FsEntry>> list(String dir) async {
    final out = <FsEntry>[];
    await for (final e in Directory(dir).list(followLinks: false)) {
      final name = p.basename(e.path);
      if (name == '.git') continue;
      // Symbolic links (node_modules/.bin, .venv/bin/python…) show as what
      // they point to; a broken link is listed as an empty file.
      var isDir = e is Directory;
      var size = 0;
      try {
        if (e is Link) isDir = await FileSystemEntity.type(e.path) == FileSystemEntityType.directory;
        if (!isDir) size = await File(e.path).length();
      } on FileSystemException {
        size = 0;
      }
      out.add(FsEntry(e.path, name, isDir, size));
    }
    return ProjectFs.sortEntries(out);
  }

  @override
  Future<Uint8List> readBytes(String path, {int max = 4 * 1024 * 1024}) async {
    final f = await File(path).open();
    try {
      return await f.read(max);
    } finally {
      await f.close();
    }
  }

  @override
  Future<int> size(String path) => File(path).length();

  @override
  Future<void> writeBytes(String path, Stream<List<int>> bytes) async {
    final sink = File(path).openWrite();
    try {
      await sink.addStream(bytes);
    } finally {
      await sink.close();
    }
  }

  @override
  Future<String> read(String path) async {
    final f = File(path);
    final size = await f.length();
    if (size > maxEditableBytes) throw FileTooLarge(path, size);
    return utf8.decode(await f.readAsBytes(), allowMalformed: true);
  }

  /// Atomic save: write a temp file then rename, so a crash or a full disk
  /// never leaves a half-written source file.
  @override
  Future<void> write(String path, String content) async {
    final tmp = File('$path.mobcode-tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(path);
  }

  @override
  Future<void> createDir(String path) => Directory(path).create(recursive: true);

  @override
  Future<void> delete(String path, {required bool isDir}) async {
    // Deleting a link removes the link, never what it points to.
    if (await FileSystemEntity.isLink(path)) {
      await Link(path).delete();
    } else if (isDir) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    await FileSystemEntity.type(from) == FileSystemEntityType.directory
        ? await Directory(from).rename(to)
        : await File(from).rename(to);
  }

  @override
  Future<ExecResult> exec(String command) async {
    final linux = LinuxEnv.instance;
    if (linux.isReady) {
      final r = await linux.run(command, cwd: root);
      return ExecResult(r.exitCode, '${r.stdout}${r.stderr}');
    }
    try {
      final r = await Process.run(
        Platform.isAndroid ? '/system/bin/sh' : 'sh',
        ['-c', command],
        workingDirectory: root,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      return ExecResult(r.exitCode, '${r.stdout}${r.stderr}');
    } on ProcessException catch (e) {
      return ExecResult(127, e.message);
    }
  }

  @override
  Future<SearchResults> search(String query, {bool regex = false, bool caseSensitive = false}) =>
      searchProject(root, query, regex: regex, caseSensitive: caseSensitive);

  @override
  Future<List<String>> quickOpen(String query) => findFiles(root, query);
}

/// Remote project over SFTP. Search and quick-open run on the server
/// (`grep` / `find`) so nothing is downloaded to scan a big repository.
class SftpFs extends ProjectFs {
  @override
  final String root;
  final SSHClient client;
  final SftpClient sftp;

  SftpFs._(this.root, this.client, this.sftp);

  static Future<SftpFs> open(SSHClient client, String remotePath) async {
    final sftp = await client.sftp();
    final abs = await sftp.absolute(remotePath);
    return SftpFs._(abs, client, sftp);
  }

  @override
  bool get isRemote => true;
  @override
  p.Context get ctx => p.posix;

  @override
  Future<List<FsEntry>> list(String dir) async {
    final names = await sftp.listdir(dir);
    return ProjectFs.sortEntries([
      for (final n in names)
        if (n.filename != '.' && n.filename != '..' && n.filename != '.git')
          FsEntry(p.posix.join(dir, n.filename), n.filename, n.attr.isDirectory, n.attr.size ?? 0),
    ]);
  }

  @override
  Future<Uint8List> readBytes(String path, {int max = 4 * 1024 * 1024}) async {
    final f = await sftp.open(path);
    try {
      return await f.readBytes(length: max);
    } finally {
      await f.close();
    }
  }

  @override
  Future<int> size(String path) async => (await sftp.stat(path)).size ?? 0;

  @override
  Future<void> writeBytes(String path, Stream<List<int>> bytes) async {
    final f = await sftp.open(path, mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate);
    try {
      await f.write(bytes.map(Uint8List.fromList));
    } finally {
      await f.close();
    }
  }

  @override
  Future<String> read(String path) async {
    final size = (await sftp.stat(path)).size ?? 0;
    if (size > maxEditableBytes) throw FileTooLarge(path, size);
    final f = await sftp.open(path);
    try {
      return utf8.decode(await f.readBytes(), allowMalformed: true);
    } finally {
      await f.close();
    }
  }

  @override
  Future<void> write(String path, String content) async {
    final tmp = '$path.mobcode-tmp';
    final f = await sftp.open(tmp, mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate);
    try {
      await f.writeBytes(Uint8List.fromList(utf8.encode(content)));
    } finally {
      await f.close();
    }
    // SFTP v3 rename fails if the target exists; posix-rename is atomic but
    // optional, so fall back to remove + rename.
    try {
      await sftp.rename(tmp, path);
    } on SftpStatusError {
      await sftp.remove(path);
      await sftp.rename(tmp, path);
    }
  }

  @override
  Future<void> createDir(String path) => sftp.mkdir(path);

  @override
  Future<void> delete(String path, {required bool isDir}) async {
    if (!isDir) return sftp.remove(path);
    await _exec('rm -rf -- ${_q(path)}');
  }

  @override
  Future<void> rename(String from, String to) => sftp.rename(from, to);

  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  @override
  Future<ExecResult> exec(String command) async {
    final session = await client.execute('cd ${_q(root)} && { $command; }');
    final out = StringBuffer();
    final decoder = const Utf8Decoder(allowMalformed: true);
    await Future.wait([
      session.stdout.cast<List<int>>().transform(decoder).forEach(out.write),
      session.stderr.cast<List<int>>().transform(decoder).forEach(out.write),
    ]);
    await session.done;
    return ExecResult(session.exitCode ?? -1, out.toString());
  }

  Future<String> _exec(String cmd) async {
    final r = await client.run(cmd);
    return utf8.decode(r, allowMalformed: true);
  }

  static const skipDirs = ['.git', 'node_modules', 'target', 'build', '.dart_tool', '.gradle'];

  /// POSIX `find` expression pruning [skipDirs] (works with BusyBox find).
  static String get _prune => '\\( ${skipDirs.map((d) => '-name ${_q(d)}').join(' -o ')} \\) -prune -o';

  /// Remote search command, portable across hosts: ripgrep if installed,
  /// else GNU grep, else POSIX `find` + `grep` (BusyBox/Alpine, which has no
  /// `--exclude-dir`). Output lines: `./path:line:text`.
  static String searchCommand(
    String root,
    String query, {
    required bool regex,
    required bool caseSensitive,
    required int max,
  }) {
    final q = _q(query);
    final rg =
        '--no-heading -n --color never ${caseSensitive ? '-s' : '-i'} ${regex ? '' : '-F'} '
        '${skipDirs.map((d) => '-g ${_q('!$d')}').join(' ')}';
    final gnu =
        '-rnI ${caseSensitive ? '' : '-i'} ${regex ? '-E' : '-F'} '
        '${skipDirs.map((d) => '--exclude-dir=${_q(d)}').join(' ')}';
    final posix = '-H -n ${caseSensitive ? '' : '-i'} ${regex ? '-E' : '-F'}';
    return 'cd ${_q(root)} && { '
        'if command -v rg >/dev/null 2>&1; then rg $rg -- $q .; '
        'elif grep --exclude-dir=x -rnI -F x /dev/null >/dev/null 2>&1; [ \$? -le 1 ]; then grep $gnu -- $q .; '
        'else find . $_prune -type f -print0 | xargs -0 grep $posix -- $q; fi; '
        '} 2>/dev/null | head -n ${max + 1}';
  }

  static String listFilesCommand(String root) =>
      'cd ${_q(root)} && find . $_prune -type f -print 2>/dev/null | head -n 50000';

  /// Parses `./path:line:text` lines (shared by all three search backends).
  static SearchResults parseSearchOutput(
    String out,
    String query, {
    required bool regex,
    required bool caseSensitive,
    required int max,
  }) {
    RegExp? re;
    try {
      re = RegExp(regex ? query : RegExp.escape(query), caseSensitive: caseSensitive);
    } on FormatException {
      re = null; // server accepted an ERE Dart doesn't; column falls back to 0
    }
    final hits = <SearchHit>[];
    for (final line in const LineSplitter().convert(out)) {
      final m = RegExp(r'^(?:\./)?(.*?):(\d+):(.*)$').firstMatch(line);
      if (m == null) continue;
      final text = m.group(3)!;
      final col = re?.firstMatch(text)?.start ?? 0;
      hits.add(
        SearchHit(m.group(1)!, int.parse(m.group(2)!) - 1, col, text.length > 200 ? text.substring(0, 200) : text),
      );
    }
    final truncated = hits.length > max;
    return SearchResults(truncated ? hits.sublist(0, max) : hits, truncated, false);
  }

  @override
  Future<SearchResults> search(String query, {bool regex = false, bool caseSensitive = false}) async {
    if (query.isEmpty) return const SearchResults([], false, false);
    const max = 500;
    final out = await _exec(searchCommand(root, query, regex: regex, caseSensitive: caseSensitive, max: max));
    return parseSearchOutput(out, query, regex: regex, caseSensitive: caseSensitive, max: max);
  }

  @override
  Future<List<String>> quickOpen(String query) async {
    final out = await _exec(listFilesCommand(root));
    final scored = <(int, String)>[];
    for (final line in const LineSplitter().convert(out)) {
      final rel = line.startsWith('./') ? line.substring(2) : line;
      final s = fuzzyScore(query, rel);
      if (s != null) scored.add((s, rel));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2.compareTo(b.$2));
    return scored.take(50).map((e) => e.$2).toList();
  }

  @override
  Future<void> close() async {
    await sftp.close();
    client.close();
  }
}
