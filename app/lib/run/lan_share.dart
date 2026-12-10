import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Shares a dev server that listens on the phone's loopback with other devices on the same
/// Wi-Fi: a TCP relay on all interfaces forwards every connection to [targetPort] on
/// 127.0.0.1. It works for any protocol over TCP (HTTP, WebSocket hot reload…).
class LanShare {
  final ServerSocket _server;
  final int targetPort;
  final _sockets = <Socket>{};

  LanShare._(this._server, this.targetPort);

  int get port => _server.port;

  /// Number of connections relayed so far (shown as "opened by N").
  int connections = 0;

  /// Starts sharing. Prefers [preferredPort] (easy to type) and falls back to any free port.
  static Future<LanShare> start(int targetPort, {int preferredPort = 8080}) async {
    ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.anyIPv4, preferredPort);
    } on SocketException {
      server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    }
    final share = LanShare._(server, targetPort);
    server.listen(share._relay);
    return share;
  }

  Future<void> _relay(Socket client) async {
    connections++;
    Socket upstream;
    try {
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, targetPort, timeout: const Duration(seconds: 5));
    } catch (_) {
      client.destroy();
      return;
    }
    _sockets
      ..add(client)
      ..add(upstream);
    void close() {
      client.destroy();
      upstream.destroy();
      _sockets
        ..remove(client)
        ..remove(upstream);
    }

    client.listen(upstream.add, onDone: close, onError: (_) => close(), cancelOnError: true);
    upstream.listen(client.add, onDone: close, onError: (_) => close(), cancelOnError: true);
  }

  Future<void> close() async {
    await _server.close();
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    _sockets.clear();
  }

  /// IPv4 addresses other devices can reach, best first: Wi-Fi, then hotspot, then the rest.
  static Future<List<String>> lanAddresses() async {
    final found = <(int, String)>[];
    for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in iface.addresses) {
        if (a.isLoopback || a.isLinkLocal) continue;
        found.add((rankInterface(iface.name, a.address), a.address));
      }
    }
    found.sort((x, y) => x.$1.compareTo(y.$1));
    return [for (final f in found) f.$2];
  }

  /// Lower is better. Mobile data (rmnet, ccmni) is last: other devices can't reach it.
  static int rankInterface(String name, String address) {
    final n = name.toLowerCase();
    if (n.startsWith('wlan') || n.startsWith('wl')) return 0;
    if (n.startsWith('ap') || n.startsWith('swlan') || n.contains('softap')) return 1;
    if (n.startsWith('eth') || n.startsWith('en')) return 2;
    if (n.startsWith('rmnet') || n.startsWith('ccmni') || n.startsWith('pdp')) return 9;
    final private =
        address.startsWith('192.168.') ||
        address.startsWith('10.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(address);
    return private ? 3 : 5;
  }
}

/// Owns the Wi-Fi share for the editor, so it survives the preview panel being hidden
/// (keyboard open, another bottom tab) while friends are looking at the page.
class ShareController extends ChangeNotifier {
  LanShare? _share;
  String? _url;

  bool get active => _share != null;
  String? get url => _url;

  /// Shares [target] (a loopback URL). Returns the address to show, or null when the phone
  /// has no network other devices can reach.
  Future<String?> start(Uri target) async {
    if (_share != null && _share!.targetPort == target.port) return _url;
    await stop();
    final addrs = await LanShare.lanAddresses();
    if (addrs.isEmpty) return null;
    _share = await LanShare.start(target.port);
    _url = 'http://${addrs.first}:${_share!.port}${target.path}';
    notifyListeners();
    return _url;
  }

  Future<void> stop() async {
    final s = _share;
    if (s == null) return;
    _share = null;
    _url = null;
    notifyListeners();
    await s.close();
  }

  @override
  void dispose() {
    _share?.close();
    super.dispose();
  }
}
