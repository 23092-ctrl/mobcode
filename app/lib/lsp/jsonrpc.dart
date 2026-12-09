import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import '../l10n.dart';

/// LSP base protocol framing: `Content-Length: N\r\n\r\n<N bytes of JSON>`.
///
/// Incremental: bytes may arrive split anywhere (mid-header, mid-body, several
/// messages per chunk) — SSH channels and pipes give no message boundaries.
class LspFramer {
  final _buf = BytesBuilder(copy: true);

  /// Bytes needed before parsing is worth attempting: a large body arriving
  /// in many small SSH packets is buffered, not re-scanned per packet.
  int _needed = 0;

  /// Max accepted message size; a broken/hostile server cannot make the phone
  /// allocate unbounded memory.
  static const maxMessageBytes = 64 * 1024 * 1024;

  /// Feeds bytes, returns every complete JSON message now available.
  List<Object?> add(List<int> chunk) {
    _buf.add(chunk);
    if (_buf.length < _needed) return [];
    final data = _buf.takeBytes();
    final out = <Object?>[];
    var pos = 0;
    while (true) {
      final headerEnd = _indexOf(data, [13, 10, 13, 10], pos);
      if (headerEnd < 0) {
        if (data.length - pos > 8192) throw FormatException(tr('LSP: header too long', 'LSP: en-tête trop long'));
        _needed = data.length - pos + 1;
        break;
      }
      final header = ascii.decode(data.sublist(pos, headerEnd), allowInvalid: true);
      int? length;
      for (final line in header.split('\r\n')) {
        final colon = line.indexOf(':');
        if (colon > 0 && line.substring(0, colon).trim().toLowerCase() == 'content-length') {
          length = int.tryParse(line.substring(colon + 1).trim());
        }
      }
      if (length == null || length < 0 || length > maxMessageBytes) {
        throw FormatException(tr('LSP: invalid header “$header”', 'LSP: en-tête invalide « $header »'));
      }
      final bodyStart = headerEnd + 4;
      if (data.length - bodyStart < length) {
        _needed = bodyStart + length - pos;
        break;
      }
      out.add(jsonDecode(utf8.decode(Uint8List.sublistView(data, bodyStart, bodyStart + length))));
      pos = bodyStart + length;
      _needed = 0;
    }
    if (pos < data.length) _buf.add(Uint8List.sublistView(data, pos));
    return out;
  }

  static int _indexOf(Uint8List data, List<int> needle, int from) {
    outer:
    for (var i = from; i <= data.length - needle.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (data[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  static Uint8List encode(Object message) {
    final body = utf8.encode(jsonEncode(message));
    return Uint8List.fromList([...ascii.encode('Content-Length: ${body.length}\r\n\r\n'), ...body]);
  }
}

class JsonRpcError implements Exception {
  final int code;
  final String message;
  final Object? data;
  JsonRpcError(this.code, this.message, [this.data]);

  /// The request was cancelled or the server is going away.
  bool get isCancelled => code == -32800 || code == -32801;

  @override
  String toString() => 'LSP $code: $message';
}

typedef RequestHandler = FutureOr<Object?> Function(String method, Object? params);

/// Bidirectional JSON-RPC 2.0 peer over a byte stream.
class JsonRpcPeer {
  final void Function(Uint8List bytes) _write;
  final _framer = LspFramer();
  final _pending = <int, Completer<Object?>>{};
  final _notifications = StreamController<(String, Object?)>.broadcast();
  final _closed = Completer<void>();
  RequestHandler? onRequest;
  int _nextId = 1;
  StreamSubscription<List<int>>? _sub;

  JsonRpcPeer(Stream<List<int>> input, this._write) {
    _sub = input.listen(_onData, onDone: () => close(tr('stream closed', 'flux fermé')), onError: (Object e) => close('$e'));
  }

  Stream<(String, Object?)> get notifications => _notifications.stream;
  Future<void> get done => _closed.future;
  bool get isClosed => _closed.isCompleted;

  void _onData(List<int> chunk) {
    List<Object?> messages;
    try {
      messages = _framer.add(chunk);
    } catch (e) {
      close('$e');
      return;
    }
    for (final m in messages) {
      if (m is Map<String, dynamic>) _dispatch(m);
    }
  }

  void _dispatch(Map<String, dynamic> m) {
    final id = m['id'];
    final method = m['method'];
    if (method is String) {
      if (id == null) {
        _notifications.add((method, m['params']));
      } else {
        _answer(id, method, m['params']);
      }
      return;
    }
    // Response to one of our requests.
    final c = id is int ? _pending.remove(id) : null;
    if (c == null) return;
    final err = m['error'];
    if (err is Map) {
      c.completeError(JsonRpcError((err['code'] as num?)?.toInt() ?? -1, '${err['message']}', err['data']));
    } else {
      c.complete(m['result']);
    }
  }

  Future<void> _answer(Object id, String method, Object? params) async {
    final handler = onRequest;
    try {
      if (handler == null) throw JsonRpcError(-32601, 'Method not found: $method');
      final result = await handler(method, params);
      _send({'jsonrpc': '2.0', 'id': id, 'result': result});
    } on JsonRpcError catch (e) {
      _send({
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': e.code, 'message': e.message},
      });
    } catch (e) {
      _send({
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32603, 'message': '$e'},
      });
    }
  }

  void _send(Map<String, Object?> m) {
    if (isClosed) return;
    _write(LspFramer.encode(m));
  }

  Future<Object?> request(String method, [Object? params, Duration timeout = const Duration(seconds: 30)]) {
    if (isClosed) return Future.error(StateError(tr('LSP server stopped', 'Serveur LSP arrêté')));
    final id = _nextId++;
    final c = Completer<Object?>();
    _pending[id] = c;
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params});
    return c.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        notify(r'$/cancelRequest', {'id': id});
        throw TimeoutException('LSP $method', timeout);
      },
    );
  }

  void notify(String method, [Object? params]) => _send({'jsonrpc': '2.0', 'method': method, 'params': ?params});

  void close([String? reason]) {
    reason ??= tr('closed', 'fermé');
    if (isClosed) return;
    _closed.complete();
    _sub?.cancel();
    for (final c in _pending.values) {
      c.completeError(StateError(tr('LSP server stopped ($reason)', 'Serveur LSP arrêté ($reason)')));
    }
    _pending.clear();
    _notifications.close();
  }
}
