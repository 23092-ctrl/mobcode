import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/lan_share.dart';
import 'package:mobcode/run/static_server.dart';

void main() {
  late Directory dir;
  late StaticServer server;
  final client = HttpClient();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mobcode-static');
    await File('${dir.path}/index.html').writeAsString('<html><body><h1>Hi</h1></body></html>');
    await File('${dir.path}/style.css').writeAsString('h1{color:red}');
    await Directory('${dir.path}/about').create();
    await File('${dir.path}/about/index.html').writeAsString('<p>About</p>');
    await File('${dir.path}/contact.html').writeAsString('<p>Contact</p>');
    await File('${dir.path}/../mobcode-secret.txt').writeAsString('TOP-SECRET-CONTENT');
    server = await StaticServer.start(root: dir.path, read: (p) => File(p).readAsBytes());
  });

  tearDown(() async {
    await server.close();
    await dir.delete(recursive: true);
    final secret = File('${dir.path}/../mobcode-secret.txt');
    if (secret.existsSync()) secret.deleteSync();
  });

  Future<(int, String, String?)> get(String path, {int? port}) async {
    final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:${port ?? server.port}$path'))).close();
    return (res.statusCode, await res.transform(utf8.decoder).join(), res.headers.contentType?.mimeType);
  }

  test('serves index.html with the live-reload script injected before </body>', () async {
    final (code, body, type) = await get('/');
    expect(code, 200);
    expect(type, 'text/html');
    expect(body, startsWith('<html><body><h1>Hi</h1>'));
    expect(body, contains(StaticServer.reloadPath));
    expect(body.indexOf(StaticServer.reloadPath), lessThan(body.indexOf('</body>')));
  });

  test('serves assets with their type, untouched', () async {
    final (code, body, type) = await get('/style.css');
    expect((code, body, type), (200, 'h1{color:red}', 'text/css'));
  });

  test('clean URLs: /about → about/index.html, /contact → contact.html', () async {
    expect((await get('/about/')).$2, contains('<p>About</p>'));
    expect((await get('/about')).$2, contains('<p>About</p>'));
    expect((await get('/contact')).$2, contains('<p>Contact</p>'));
    expect((await get('/missing.png')).$1, 404);
  });

  test('never serves files outside the project', () async {
    expect(StaticServer.resolve('/../mobcode-secret.txt'), isNull);
    expect(StaticServer.resolve('/%2e%2e/mobcode-secret.txt'), isNull);
    expect(StaticServer.resolve('/a/../../x'), isNull);
    final (code, body, _) = await get('/%2e%2e/mobcode-secret.txt');
    expect(code, isNot(200));
    expect(body, isNot(contains('TOP-SECRET-CONTENT')));
    // Raw request, so no client normalizes the path first.
    for (final path in ['/../mobcode-secret.txt', '/%2e%2e/mobcode-secret.txt', '/..%2fmobcode-secret.txt']) {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      s.write('GET $path HTTP/1.0\r\n\r\n');
      final raw = await utf8.decoder.bind(s).join();
      s.destroy();
      expect(raw, isNot(contains('TOP-SECRET-CONTENT')), reason: path);
      expect(raw, isNot(startsWith('HTTP/1.1 200')), reason: path);
    }
  });

  test('a save reloads open pages, also through the Wi-Fi share', () async {
    final share = await LanShare.start(server.port, preferredPort: 0);
    addTearDown(share.close);
    for (final port in [server.port, share.port]) {
      final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port${StaticServer.reloadPath}'))).close();
      expect(res.headers.contentType?.mimeType, 'text/event-stream');
      final lines = res.transform(utf8.decoder).transform(const LineSplitter());
      final reload = lines.firstWhere((l) => l == 'data: reload');
      // Give the subscription a moment to register before the save.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.changed();
      expect(await reload.timeout(const Duration(seconds: 5)), 'data: reload');
    }
  });
}
