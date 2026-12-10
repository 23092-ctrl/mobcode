import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/lan_share.dart';

void main() {
  test('relays HTTP from all interfaces to the loopback dev server', () async {
    final dev = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => dev.close(force: true));
    dev.listen((r) {
      r.response
        ..headers.contentType = ContentType.html
        ..write('<h1>hello from ${r.uri.path}</h1>')
        ..close();
    });

    final share = await LanShare.start(dev.port, preferredPort: 0);
    addTearDown(share.close);

    // Reach the relay through a non-loopback address when the machine has one, like a
    // classmate's phone on the same Wi-Fi would.
    final addrs = await LanShare.lanAddresses();
    final host = addrs.isEmpty ? '127.0.0.1' : addrs.first;
    final client = HttpClient();
    addTearDown(client.close);
    for (final path in ['/', '/about']) {
      final res = await (await client.getUrl(Uri.parse('http://$host:${share.port}$path'))).close();
      expect(res.statusCode, 200);
      expect(await res.transform(utf8.decoder).join(), '<h1>hello from $path</h1>');
    }
    expect(share.connections, greaterThanOrEqualTo(1));
  });

  test('a stopped dev server closes the connection instead of hanging', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close();

    final share = await LanShare.start(deadPort, preferredPort: 0);
    addTearDown(share.close);
    final s = await Socket.connect(InternetAddress.loopbackIPv4, share.port);
    s.done.ignore(); // the relay may reset the connection: that's the expected outcome
    s.write('GET / HTTP/1.0\r\n\r\n');
    // Closed (EOF) or reset: either way no bytes and no hang.
    var got = 0;
    try {
      got = await s.fold<int>(0, (n, b) => n + b.length).timeout(const Duration(seconds: 10));
    } on SocketException {
      got = 0;
    }
    expect(got, 0);
  });

  test('falls back to a free port when the preferred one is taken', () async {
    final busy = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    addTearDown(busy.close);
    final share = await LanShare.start(1, preferredPort: busy.port);
    addTearDown(share.close);
    expect(share.port, isNot(busy.port));
  });

  test('the share outlives the preview panel and is reused for the same server', () async {
    final dev = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => dev.close(force: true));
    dev.listen((r) => r.response
      ..write('ok')
      ..close());
    final c = ShareController();
    addTearDown(c.dispose);
    final target = Uri.parse('http://127.0.0.1:${dev.port}/');
    final url = await c.start(target);
    if (url == null) return markTestSkipped('no non-loopback network on this machine');
    expect(c.active, isTrue);
    expect(await c.start(target), url, reason: 'same server: same address, no restart');
    final port = Uri.parse(url).port;
    final res = await (await HttpClient().getUrl(Uri.parse('http://127.0.0.1:$port/'))).close();
    expect(await res.transform(utf8.decoder).join(), 'ok');
    await c.stop();
    expect(c.active, isFalse);
    await expectLater(Socket.connect(InternetAddress.loopbackIPv4, port), throwsA(isA<SocketException>()));
  });

  test('Wi-Fi first, mobile data last', () {
    expect(LanShare.rankInterface('wlan0', '192.168.1.20'), 0);
    expect(LanShare.rankInterface('ap0', '192.168.43.1'), 1);
    expect(LanShare.rankInterface('rmnet_data0', '10.12.0.4'), 9);
    expect(LanShare.rankInterface('tun0', '10.8.0.2'), 3);
    expect(LanShare.rankInterface('tun0', '100.64.1.2'), 5);
  });
}
