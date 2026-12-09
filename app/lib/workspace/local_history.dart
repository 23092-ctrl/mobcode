import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One saved version of a file.
class HistoryEntry {
  final File file;
  final DateTime time;
  const HistoryEntry(this.file, this.time);
}

/// Versions of every file kept by MobCode at each save (and when a file is
/// first opened), independent of git: undo a bad edit from last week, or
/// recover a file deleted by mistake. Stored in the app's private storage.
class LocalHistory {
  final Directory base;
  static const maxVersions = 40;
  LocalHistory(this.base);

  static Future<LocalHistory> forProject(String projectId) async {
    final support = await getApplicationSupportDirectory();
    return LocalHistory(Directory(p.join(support.path, 'history', projectId)));
  }

  /// Folder of one file: a stable, filesystem-safe key of its project path.
  Directory _dir(String relPath) {
    var h = 0xcbf29ce484222325;
    for (final b in utf8.encode(relPath)) {
      h = ((h ^ b) * 0x100000001b3) & 0x7fffffffffffffff;
    }
    final safe = relPath.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final tail = safe.length > 60 ? safe.substring(safe.length - 60) : safe;
    return Directory(p.join(base.path, '${h.toRadixString(16)}_$tail'));
  }

  Future<List<HistoryEntry>> list(String relPath) async {
    final d = _dir(relPath);
    if (!await d.exists()) return const [];
    final out = <HistoryEntry>[];
    await for (final f in d.list()) {
      if (f is! File) continue;
      final ms = int.tryParse(p.basenameWithoutExtension(f.path));
      if (ms != null) out.add(HistoryEntry(f, DateTime.fromMillisecondsSinceEpoch(ms)));
    }
    out.sort((a, b) => b.time.compareTo(a.time));
    return out;
  }

  /// Keeps [text] as a new version unless it equals the latest one.
  Future<void> record(String relPath, String text, {DateTime? at}) async {
    try {
      final d = _dir(relPath);
      await d.create(recursive: true);
      final versions = await list(relPath);
      if (versions.isNotEmpty && await versions.first.file.readAsString() == text) return;
      final t = at ?? DateTime.now();
      await File(p.join(d.path, '${t.millisecondsSinceEpoch}.txt')).writeAsString(text);
      await File(p.join(d.path, 'path')).writeAsString(relPath);
      for (final old in versions.skip(maxVersions - 1)) {
        await old.file.delete();
      }
    } catch (_) {
      // History is a safety net: it never makes a save fail.
    }
  }
}

/// A line of a diff: ' ' same, '-' only in the old text, '+' only in the new.
typedef DiffLine = (String, String);

/// Line diff of [a] → [b]: common prefix/suffix trimmed, LCS on the middle
/// (bounded so a huge rewrite stays fast: beyond it, old block then new).
List<DiffLine> lineDiff(String a, String b, {int maxCells = 4000000}) {
  final x = a.split('\n'), y = b.split('\n');
  var pre = 0;
  while (pre < x.length && pre < y.length && x[pre] == y[pre]) {
    pre++;
  }
  var suf = 0;
  while (suf < x.length - pre && suf < y.length - pre && x[x.length - 1 - suf] == y[y.length - 1 - suf]) {
    suf++;
  }
  final xm = x.sublist(pre, x.length - suf), ym = y.sublist(pre, y.length - suf);
  final out = <DiffLine>[for (final l in x.take(pre)) (' ', l)];
  if (xm.length * ym.length > maxCells) {
    out
      ..addAll([for (final l in xm) ('-', l)])
      ..addAll([for (final l in ym) ('+', l)]);
  } else {
    final n = xm.length, m = ym.length;
    final lcs = List.generate(n + 1, (_) => List.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        lcs[i][j] = xm[i] == ym[j] ? lcs[i + 1][j + 1] + 1 : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
      }
    }
    var i = 0, j = 0;
    while (i < n && j < m) {
      if (xm[i] == ym[j]) {
        out.add((' ', xm[i]));
        i++;
        j++;
      } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
        out.add(('-', xm[i++]));
      } else {
        out.add(('+', ym[j++]));
      }
    }
    while (i < n) {
      out.add(('-', xm[i++]));
    }
    while (j < m) {
      out.add(('+', ym[j++]));
    }
  }
  out.addAll([for (final l in x.skip(x.length - suf)) (' ', l)]);
  return out;
}
