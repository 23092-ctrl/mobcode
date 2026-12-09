import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

final _ansi = RegExp(r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*\x07|[@-Z\\-_])');
final _localUrl = RegExp(r'https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\])(?::(\d{2,5}))?(/[^\s"<>]*)?');

/// Dev-server URL printed by a tool ("Local: http://localhost:5173/",
/// "Running on http://0.0.0.0:8000"), normalized to 127.0.0.1. Null if none.
Uri? detectLocalUrl(String output) {
  final text = output.replaceAll(_ansi, '');
  Uri? found;
  for (final m in _localUrl.allMatches(text)) {
    final port = int.tryParse(m.group(1) ?? '') ?? (m.group(0)!.startsWith('https') ? 443 : 80);
    if (port < 1 || port > 65535) continue;
    var path = m.group(2) ?? '/';
    path = path.replaceAll(RegExp(r'[.,;:)\]]+$'), '');
    found = Uri(
      scheme: m.group(0)!.startsWith('https') ? 'https' : 'http',
      host: '127.0.0.1',
      port: port,
      path: path.isEmpty ? '/' : path,
    );
  }
  return found;
}

/// Forwards a local loopback port to a port on the SSH host, so a dev server
/// running remotely opens in the phone's WebView.
class PortForward {
  final ServerSocket _server;
  final int remotePort;
  final _channels = <SSHForwardChannel>{};

  PortForward._(this._server, this.remotePort);

  int get localPort => _server.port;

  static Future<PortForward> start(SSHClient client, int remotePort) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final pf = PortForward._(server, remotePort);
    server.listen((socket) async {
      try {
        final ch = await client.forwardLocal('127.0.0.1', remotePort);
        pf._channels.add(ch);
        socket.listen(ch.sink.add, onDone: () => ch.sink.close(), onError: (_) => ch.sink.close());
        ch.stream.listen(socket.add, onDone: socket.destroy, onError: (_) => socket.destroy());
        unawaited(ch.done.whenComplete(() => pf._channels.remove(ch)));
      } catch (_) {
        socket.destroy();
      }
    });
    return pf;
  }

  Future<void> close() async {
    await _server.close();
    for (final c in _channels.toList()) {
      await c.close();
    }
  }
}
