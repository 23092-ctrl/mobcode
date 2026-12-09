import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One request of a `.http` / `.rest` file (VS Code REST Client and
/// JetBrains HTTP Client format).
class HttpRequestSpec {
  final String name;
  final String method;
  final String url;
  final List<(String, String)> headers;
  final String body;
  final int line; // 0-based line of the request line
  const HttpRequestSpec(this.name, this.method, this.url, this.headers, this.body, this.line);
}

class HttpResult {
  final int status;
  final String reason;
  final List<(String, String)> headers;
  final String body;
  final int bytes;
  final Duration time;
  const HttpResult(this.status, this.reason, this.headers, this.body, this.bytes, this.time);

  String? header(String name) => headers.where((h) => h.$1.toLowerCase() == name.toLowerCase()).firstOrNull?.$2;

  /// Body re-indented when it is JSON.
  String get prettyBody {
    final ct = header('content-type') ?? '';
    final t = body.trimLeft();
    if (ct.contains('json') || t.startsWith('{') || t.startsWith('[')) {
      try {
        return const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
      } catch (_) {}
    }
    return body;
  }
}

const _methods = {'GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS', 'TRACE', 'CONNECT'};
final _rnd = Random();

/// `{{name}}` from `@name = value` lines (file-level, later wins) and the
/// dynamic `{{$guid}}`, `{{$timestamp}}`, `{{$randomInt min max}}`.
String _expand(String s, Map<String, String> vars) => s.replaceAllMapped(RegExp(r'\{\{\s*([^}]+?)\s*\}\}'), (m) {
  final k = m[1]!;
  if (k == r'$guid' || k == r'$uuid') {
    String h(int n) => List.generate(n, (_) => _rnd.nextInt(16).toRadixString(16)).join();
    return '${h(8)}-${h(4)}-4${h(3)}-${'89ab'[_rnd.nextInt(4)]}${h(3)}-${h(12)}';
  }
  if (k == r'$timestamp') return '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
  if (k == r'$isoTimestamp') return DateTime.now().toUtc().toIso8601String();
  final ri = RegExp(r'^\$randomInt\s+(-?\d+)\s+(-?\d+)$').firstMatch(k);
  if (ri != null) {
    final a = int.parse(ri[1]!), b = int.parse(ri[2]!);
    return '${a + _rnd.nextInt(max(1, b - a))}';
  }
  return vars[k] ?? m[0]!;
});

/// Parses every request of [text] (variables already substituted).
List<HttpRequestSpec> parseHttpFile(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  final vars = <String, String>{};
  for (final l in lines) {
    final m = RegExp(r'^@([\w.-]+)\s*=\s*(.*)$').firstMatch(l.trim());
    if (m != null) vars[m[1]!] = m[2]!.trim();
  }
  // Variables may reference earlier ones.
  for (var pass = 0; pass < 3; pass++) {
    vars.updateAll((k, v) => _expand(v, vars));
  }

  final out = <HttpRequestSpec>[];
  var i = 0;
  while (i < lines.length) {
    // Skip to a request line, remembering a "### name" / "# @name x" title.
    String? name;
    while (i < lines.length) {
      final t = lines[i].trim();
      if (t.startsWith('###')) {
        final n = t.substring(3).trim();
        if (n.isNotEmpty) name = n;
      } else if (RegExp(r'^(#|//)\s*@name\s+(.+)$').firstMatch(t) case final m?) {
        name = m[2]!.trim();
      } else if (t.isNotEmpty && !t.startsWith('#') && !t.startsWith('//') && !t.startsWith('@')) {
        break;
      }
      i++;
    }
    if (i >= lines.length) break;
    final start = i;
    final first = _expand(lines[i].trim(), vars);
    final parts = first.split(RegExp(r'\s+'));
    String method = 'GET', url;
    if (_methods.contains(parts.first.toUpperCase())) {
      method = parts.first.toUpperCase();
      url = parts.length > 1 ? parts[1] : '';
    } else {
      url = parts.first;
    }
    i++;
    // Continuation lines of a long query string (?a=1 / &b=2).
    while (i < lines.length && RegExp(r'^\s*[?&]').hasMatch(lines[i])) {
      url += _expand(lines[i].trim(), vars);
      i++;
    }
    final headers = <(String, String)>[];
    while (i < lines.length && lines[i].trim().isNotEmpty && !lines[i].trim().startsWith('###')) {
      final h = lines[i];
      final c = h.indexOf(':');
      if (c > 0 && !h.trimLeft().startsWith('#')) headers.add((h.substring(0, c).trim(), _expand(h.substring(c + 1).trim(), vars)));
      i++;
    }
    final body = <String>[];
    if (i < lines.length && lines[i].trim().isEmpty) i++;
    while (i < lines.length && !lines[i].trim().startsWith('###')) {
      body.add(lines[i]);
      i++;
    }
    final b = _expand(body.join('\n').trim(), vars);
    out.add(HttpRequestSpec(name ?? '$method $url', method, url, headers, b, start));
  }
  return out;
}

/// The request whose block contains [line] (0-based), or the last before it.
HttpRequestSpec? requestAtLine(List<HttpRequestSpec> all, int line) {
  HttpRequestSpec? best;
  for (final r in all) {
    if (r.line <= line) best = r;
  }
  return best ?? all.firstOrNull;
}

/// Sends [r] from the phone (localhost reaches dev servers started in MobCode).
Future<HttpResult> sendHttp(HttpRequestSpec r, {Duration timeout = const Duration(seconds: 30)}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  final sw = Stopwatch()..start();
  try {
    var uri = Uri.parse(r.url);
    if (!uri.hasScheme) uri = Uri.parse('http://${r.url}');
    final req = await client.openUrl(r.method, uri).timeout(timeout);
    req.followRedirects = true;
    for (final (k, v) in r.headers) {
      req.headers.set(k, v, preserveHeaderCase: true);
    }
    if (r.body.isNotEmpty) {
      final bytes = utf8.encode(r.body);
      if (!r.headers.any((h) => h.$1.toLowerCase() == 'content-type')) {
        final t = r.body.trimLeft();
        req.headers.contentType = t.startsWith('{') || t.startsWith('[') ? ContentType.json : ContentType.text;
      }
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final data = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout);
    sw.stop();
    final headers = <(String, String)>[];
    res.headers.forEach((k, v) {
      for (final x in v) {
        headers.add((k, x));
      }
    });
    return HttpResult(res.statusCode, res.reasonPhrase, headers, utf8.decode(data, allowMalformed: true), data.length, sw.elapsed);
  } finally {
    client.close(force: true);
  }
}
