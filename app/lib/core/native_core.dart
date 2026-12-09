import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Bindings to `libmobcode_core` (Rust, see `core/src/ffi.rs`).
///
/// The native library is optional: when it is not bundled (e.g. Android
/// Rust targets not built yet) every call falls back to a Dart
/// implementation with the same results, just slower on huge projects.
class NativeCore {
  final DynamicLibrary _lib;
  NativeCore._(this._lib);

  static NativeCore? _instance;
  static bool _tried = false;

  static NativeCore? get instance {
    if (!_tried) {
      _tried = true;
      try {
        final name = Platform.isAndroid || Platform.isLinux
            ? 'libmobcode_core.so'
            : Platform.isMacOS
            ? 'libmobcode_core.dylib'
            : 'mobcode_core.dll';
        _instance = NativeCore._(DynamicLibrary.open(name));
      } catch (_) {
        _instance = null;
      }
    }
    return _instance;
  }

  static bool get available => instance != null;

  late final _free = _lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('mc_string_free');
  late final _search = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)
      >('mc_search');
  late final _findFiles = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>, int)
      >('mc_find_files');

  dynamic _unwrap(Pointer<Utf8> ptr) {
    final s = ptr.toDartString();
    _free(ptr);
    final env = jsonDecode(s) as Map<String, dynamic>;
    if (env['ok'] != true) throw StateError(env['error'] as String? ?? 'native error');
    return env['value'];
  }

  T _withStrings<T>(List<String> args, T Function(List<Pointer<Utf8>>) f) {
    final ptrs = args.map((a) => a.toNativeUtf8()).toList();
    try {
      return f(ptrs);
    } finally {
      for (final ptr in ptrs) {
        malloc.free(ptr);
      }
    }
  }

  Map<String, dynamic> search(String root, Map<String, dynamic> opts) =>
      _withStrings([root, jsonEncode(opts)], (a) => _unwrap(_search(a[0], a[1])) as Map<String, dynamic>);

  List<String> findFiles(String root, String query, int limit) =>
      _withStrings([root, query], (a) => (_unwrap(_findFiles(a[0], a[1], limit)) as List).cast<String>());
}

class SearchHit {
  final String path;
  final int line;
  final int col;
  final String text;
  const SearchHit(this.path, this.line, this.col, this.text);
}

class SearchResults {
  final List<SearchHit> hits;
  final bool truncated;
  final bool native;
  const SearchResults(this.hits, this.truncated, this.native);
}

const _skipDirs = {'.git', 'node_modules', 'target', 'build', '.dart_tool', '.gradle', '.idea'};

/// Project search off the UI thread.
Future<SearchResults> searchProject(
  String root,
  String query, {
  bool regex = false,
  bool caseSensitive = false,
  int maxResults = 500,
}) {
  return Isolate.run(() {
    final native = NativeCore.instance;
    if (native != null) {
      final r = native.search(root, {
        'query': query,
        'regex': regex,
        'case_sensitive': caseSensitive,
        'max_results': maxResults,
      });
      return SearchResults(
        (r['matches'] as List)
            .map((m) => SearchHit(m['path'] as String, m['line'] as int, m['col'] as int, m['text'] as String))
            .toList(),
        r['truncated'] as bool,
        true,
      );
    }
    return _dartSearch(root, query, regex, caseSensitive, maxResults);
  });
}

SearchResults _dartSearch(String root, String query, bool regex, bool caseSensitive, int max) {
  if (query.isEmpty) return const SearchResults([], false, false);
  final re = RegExp(regex ? query : RegExp.escape(query), caseSensitive: caseSensitive);
  final hits = <SearchHit>[];
  for (final f in walkFiles(root)) {
    if (f.lengthSync() > 2 * 1024 * 1024) continue;
    String text;
    try {
      text = f.readAsStringSync();
    } catch (_) {
      continue; // binary / not UTF-8
    }
    if (text.contains('\u0000')) continue;
    final lines = const LineSplitter().convert(text);
    for (var i = 0; i < lines.length; i++) {
      final m = re.firstMatch(lines[i]);
      if (m == null) continue;
      if (hits.length >= max) return SearchResults(hits, true, false);
      final line = lines[i];
      hits.add(
        SearchHit(
          p.relative(f.path, from: root),
          i,
          line.substring(0, m.start).runes.length,
          line.length > 200 ? line.substring(0, 200) : line,
        ),
      );
    }
  }
  return SearchResults(hits, false, false);
}

/// Files under [root], skipping hidden and build directories.
Iterable<File> walkFiles(String root) sync* {
  final stack = [Directory(root)];
  while (stack.isNotEmpty) {
    final dir = stack.removeLast();
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      continue;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.') || _skipDirs.contains(name)) continue;
      if (e is Directory) {
        stack.add(e);
      } else if (e is File) {
        yield e;
      }
    }
  }
}

/// Same scoring as `core/src/search.rs::fuzzy_score`.
int? fuzzyScore(String query, String candidate) {
  final q = query.toLowerCase().replaceAll(RegExp(r'\s'), '');
  if (q.isEmpty) return 0;
  final c = candidate.toLowerCase();
  var qi = 0, score = 0, run = 0, prev = -2;
  for (var i = 0; i < c.length && qi < q.length; i++) {
    if (c[i] != q[qi]) continue;
    run = prev == i - 1 ? run + 1 : 1;
    score += 10 * run;
    if (i == 0 || '/_-.'.contains(c[i - 1])) score += 15;
    prev = i;
    qi++;
  }
  return qi == q.length ? score - c.length : null;
}

Future<List<String>> findFiles(String root, String query, {int limit = 50}) {
  return Isolate.run(() {
    final native = NativeCore.instance;
    if (native != null) return native.findFiles(root, query, limit);
    final scored = <(int, String)>[];
    for (final f in walkFiles(root)) {
      final rel = p.relative(f.path, from: root);
      final s = fuzzyScore(query, rel);
      if (s != null) scored.add((s, rel));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2.compareTo(b.$2));
    return scored.take(limit).map((e) => e.$2).toList();
  });
}
