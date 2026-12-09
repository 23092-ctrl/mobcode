import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Built-in web server for HTML/CSS/JS projects: no Linux, Node or Python needed. Serves the
/// project through [read] (local disk or SFTP) on the phone's loopback, and reloads open pages
/// when [changed] is called (on every save), including pages opened from other phones through
/// the Wi-Fi share.
class StaticServer {
  final HttpServer _http;
  final String root;
  final Future<Uint8List> Function(String path) _read;
  final _listeners = <HttpResponse>{};

  StaticServer._(this._http, this.root, this._read);

  int get port => _http.port;

  static const reloadPath = '/__mobcode/reload';

  /// Injected into HTML pages: reload when the server says a file changed.
  static const reloadScript =
      '<script>(function(){var s=new EventSource("$reloadPath");'
      's.onmessage=function(){location.reload()};})();</script>';

  static Future<StaticServer> start({required String root, required Future<Uint8List> Function(String path) read}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = StaticServer._(http, root.endsWith('/') ? root.substring(0, root.length - 1) : root, read);
    http.listen(server._handle);
    return server;
  }

  /// A project file was saved: open pages reload.
  void changed() {
    for (final r in _listeners.toList()) {
      try {
        r.write('data: reload\n\n');
        unawaited(r.flush().catchError((_) => _listeners.remove(r)));
      } catch (_) {
        _listeners.remove(r);
      }
    }
  }

  Future<void> close() async {
    for (final r in _listeners.toList()) {
      unawaited(r.close().catchError((_) {}));
    }
    _listeners.clear();
    await _http.close(force: true);
  }

  /// Project-relative path for a URL path, or null when it tries to leave the project.
  static String? resolve(String urlPath) {
    String decoded;
    try {
      decoded = Uri.decodeComponent(urlPath);
    } on ArgumentError {
      return null;
    }
    final parts = <String>[];
    for (final s in decoded.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..' || s.contains('\\') || s.contains('\x00')) return null;
      parts.add(s);
    }
    var rel = parts.join('/');
    if (decoded.endsWith('/') || rel.isEmpty) rel = rel.isEmpty ? 'index.html' : '$rel/index.html';
    return rel;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (req.uri.path == reloadPath) return _subscribe(res);
    final rel = resolve(req.uri.path);
    if (rel == null) {
      res.statusCode = HttpStatus.forbidden;
      return res.close();
    }
    var data = await _tryRead(rel);
    var served = rel;
    // "/about" → about.html or about/index.html, as static hosts do.
    if (data == null && !rel.split('/').last.contains('.')) {
      for (final alt in ['$rel.html', '$rel/index.html']) {
        data = await _tryRead(alt);
        if (data != null) {
          served = alt;
          break;
        }
      }
    }
    if (data == null) {
      res
        ..statusCode = HttpStatus.notFound
        ..headers.contentType = ContentType.html
        ..write('<!doctype html><meta name="viewport" content="width=device-width">'
            '<p style="font-family:sans-serif">Not found: /${const HtmlEscape().convert(rel)}</p>$reloadScript');
      return res.close();
    }
    final type = contentTypeFor(served);
    res.headers.set(HttpHeaders.contentTypeHeader, type);
    if (type.startsWith('text/html')) {
      res.add(utf8.encode(injectReload(utf8.decode(data, allowMalformed: true))));
    } else {
      res.add(data);
    }
    await res.close();
  }

  Future<Uint8List?> _tryRead(String rel) async {
    try {
      return await _read('$root/$rel');
    } catch (_) {
      return null;
    }
  }

  Future<void> _subscribe(HttpResponse res) async {
    res.bufferOutput = false;
    res.headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream');
    res.write(': connected\n\n');
    await res.flush();
    _listeners.add(res);
    unawaited(res.done.whenComplete(() => _listeners.remove(res)).catchError((_) {}));
  }

  static String injectReload(String html) {
    final i = html.toLowerCase().lastIndexOf('</body>');
    return i < 0 ? '$html$reloadScript' : '${html.substring(0, i)}$reloadScript${html.substring(i)}';
  }

  static String contentTypeFor(String path) {
    final ext = path.contains('.') ? path.substring(path.lastIndexOf('.') + 1).toLowerCase() : '';
    return switch (ext) {
      'html' || 'htm' => 'text/html; charset=utf-8',
      'css' => 'text/css; charset=utf-8',
      'js' || 'mjs' => 'text/javascript; charset=utf-8',
      'json' || 'map' => 'application/json; charset=utf-8',
      'svg' => 'image/svg+xml',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'ico' => 'image/x-icon',
      'wasm' => 'application/wasm',
      'woff' => 'font/woff',
      'woff2' => 'font/woff2',
      'ttf' => 'font/ttf',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'ogg' => 'audio/ogg',
      'mp4' => 'video/mp4',
      'webm' => 'video/webm',
      'txt' || 'md' => 'text/plain; charset=utf-8',
      'xml' => 'application/xml',
      'pdf' => 'application/pdf',
      _ => 'application/octet-stream',
    };
  }
}
