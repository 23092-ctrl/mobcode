import 'dart:async';
import 'dart:convert';
import '../l10n.dart';

/// Debug Adapter Protocol transport (same `Content-Length` framing as LSP,
/// but DAP messages: request / response / event with `seq`).
class DapPeer {
  final StreamSink<List<int>> _out;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  /// Reverse requests from the adapter (e.g. `runInTerminal`), answered by us.
  Future<Map<String, dynamic>?> Function(String command, Map<String, dynamic>? args)? onRequest;

  int _seq = 0;
  final _buf = <int>[];
  bool _closed = false;
  final _done = Completer<void>();

  DapPeer(Stream<List<int>> input, this._out) {
    input.listen(_onBytes, onDone: _close, onError: (_) => _close());
  }

  Stream<Map<String, dynamic>> get events => _events.stream;
  Future<void> get done => _done.future;
  bool get isClosed => _closed;

  void _close() {
    if (_closed) return;
    _closed = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError(tr('The debugger stopped', 'Le débogueur s\'est arrêté')));
    }
    _pending.clear();
    _events.close();
    _done.complete();
  }

  void _onBytes(List<int> bytes) {
    _buf.addAll(bytes);
    while (true) {
      final headerEnd = _indexOf(_buf, const [13, 10, 13, 10]);
      if (headerEnd < 0) return;
      final header = ascii.decode(_buf.sublist(0, headerEnd), allowInvalid: true);
      final m = RegExp(r'Content-Length:\s*(\d+)', caseSensitive: false).firstMatch(header);
      if (m == null) {
        _buf.removeRange(0, headerEnd + 4);
        continue;
      }
      final len = int.parse(m[1]!);
      if (_buf.length < headerEnd + 4 + len) return;
      final body = utf8.decode(_buf.sublist(headerEnd + 4, headerEnd + 4 + len), allowMalformed: true);
      _buf.removeRange(0, headerEnd + 4 + len);
      try {
        _dispatch(jsonDecode(body) as Map<String, dynamic>);
      } catch (_) {
        // A malformed message is skipped, never fatal.
      }
    }
  }

  static int _indexOf(List<int> h, List<int> n) {
    outer:
    for (var i = 0; i <= h.length - n.length; i++) {
      for (var j = 0; j < n.length; j++) {
        if (h[i + j] != n[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  void _dispatch(Map<String, dynamic> msg) {
    switch (msg['type']) {
      case 'response':
        final c = _pending.remove((msg['request_seq'] as num).toInt());
        if (c == null) return;
        if (msg['success'] == true) {
          c.complete((msg['body'] as Map<String, dynamic>?) ?? const {});
        } else {
          final err = (msg['body'] as Map?)?['error'];
          final text = err is Map ? err['format'] : null;
          c.completeError(DapError('${text ?? msg['message'] ?? 'échec'}'));
        }
      case 'event':
        if (!_events.isClosed) _events.add(msg);
      case 'request':
        _answer(msg);
    }
  }

  Future<void> _answer(Map<String, dynamic> req) async {
    Map<String, dynamic>? body;
    var ok = true;
    try {
      body = await onRequest?.call(req['command'] as String, req['arguments'] as Map<String, dynamic>?);
    } catch (_) {
      ok = false;
    }
    _write({
      'type': 'response',
      'request_seq': req['seq'],
      'command': req['command'],
      'success': ok && onRequest != null,
      'body': ?body,
    });
  }

  void _write(Map<String, dynamic> msg) {
    if (_closed) return;
    final body = utf8.encode(jsonEncode({...msg, 'seq': ++_seq}));
    try {
      _out.add([...ascii.encode('Content-Length: ${body.length}\r\n\r\n'), ...body]);
    } catch (_) {
      _close();
    }
  }

  Future<Map<String, dynamic>> request(String command, [Map<String, dynamic>? args, Duration? timeout]) {
    if (_closed) return Future.error(StateError(tr('Debugger stopped', 'Débogueur arrêté')));
    final c = Completer<Map<String, dynamic>>();
    final seq = _seq + 1;
    _pending[seq] = c;
    _write({'type': 'request', 'command': command, 'arguments': ?args});
    return timeout == null ? c.future : c.future.timeout(timeout);
  }
}

class DapError implements Exception {
  final String message;
  DapError(this.message);
  @override
  String toString() => message;
}
