import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/lsp/jsonrpc.dart';
import 'package:mobcode/lsp/lsp_client.dart';
import 'package:mobcode/ui/lsp_widgets.dart';

List<int> frame(Object msg) => LspFramer.encode(msg);

/// In-memory fake server: answers requests with [handlers], records the rest.
class FakeServer {
  final toClient = StreamController<List<int>>();
  final received = <Map<String, dynamic>>[];
  final framer = LspFramer();
  final Map<String, Object? Function(Object? params)> handlers;
  FakeServer(this.handlers);

  void fromClient(Uint8List bytes) {
    for (final m in framer.add(bytes).cast<Map<String, dynamic>>()) {
      received.add(m);
      final method = m['method'];
      if (method != null && m['id'] != null && handlers.containsKey(method)) {
        toClient.add(frame({'jsonrpc': '2.0', 'id': m['id'], 'result': handlers[method]!(m['params'])}));
      }
    }
  }

  void send(Object msg) => toClient.add(frame(msg));
}

void main() {
  group('framing', () {
    test('handles messages split anywhere and several per chunk', () {
      final bytes = [
        ...frame({'a': 1}),
        ...frame({'b': 'é😀'}),
        ...frame({'c': 3}),
      ];
      for (final size in [1, 2, 7, 33, bytes.length]) {
        final f = LspFramer();
        final out = <Object?>[];
        for (var i = 0; i < bytes.length; i += size) {
          out.addAll(f.add(bytes.sublist(i, (i + size).clamp(0, bytes.length))));
        }
        expect(out, [
          {'a': 1},
          {'b': 'é😀'},
          {'c': 3},
        ], reason: 'chunk size $size');
      }
    });

    test('Content-Length counts bytes, not chars; extra headers ignored', () {
      final body = utf8.encode(jsonEncode({'x': 'ééé'}));
      final raw = [
        ...ascii.encode(
          'Content-Type: application/vscode-jsonrpc; charset=utf-8\r\ncontent-length: ${body.length}\r\n\r\n',
        ),
        ...body,
      ];
      expect(LspFramer().add(raw), [
        {'x': 'ééé'},
      ]);
    });

    test('rejects missing / oversized lengths and runaway headers', () {
      expect(() => LspFramer().add(ascii.encode('Foo: 1\r\n\r\n{}')), throwsFormatException);
      expect(() => LspFramer().add(ascii.encode('Content-Length: 999999999999\r\n\r\n')), throwsFormatException);
      expect(() => LspFramer().add(List.filled(9000, 65)), throwsFormatException);
    });

    test('large body in many small chunks is buffered, not re-parsed each time', () {
      final big = frame({'data': 'x' * 2000000});
      final f = LspFramer();
      var got = <Object?>[];
      for (var i = 0; i < big.length; i += 16384) {
        got = f.add(big.sublist(i, (i + 16384).clamp(0, big.length)));
        if (i + 16384 < big.length) expect(got, isEmpty);
      }
      expect((got.single as Map)['data'], hasLength(2000000));
    });
  });

  group('json-rpc peer', () {
    test('request/response, errors, server requests and close', () async {
      final server = FakeServer({'ping': (p) => 'pong'});
      final peer = JsonRpcPeer(server.toClient.stream, server.fromClient);
      peer.onRequest = (method, params) =>
          method == 'workspace/configuration' ? [null] : throw JsonRpcError(-32601, 'nope');

      expect(await peer.request('ping'), 'pong');

      final pending = peer.request('slow');
      server.send({
        'jsonrpc': '2.0',
        'id': server.received.last['id'],
        'error': {'code': -32800, 'message': 'cancelled'},
      });
      await expectLater(pending, throwsA(isA<JsonRpcError>().having((e) => e.isCancelled, 'cancelled', true)));

      server.send({'jsonrpc': '2.0', 'id': 99, 'method': 'workspace/configuration', 'params': {}});
      await pumpEventQueue();
      expect(server.received.last, {
        'jsonrpc': '2.0',
        'id': 99,
        'result': [null],
      });

      server.send({'jsonrpc': '2.0', 'id': 100, 'method': 'unknown/thing'});
      await pumpEventQueue();
      expect(server.received.last['error']['code'], -32601);

      final orphan = peer.request('never');
      peer.close('test');
      await expectLater(orphan, throwsStateError);
      await expectLater(peer.request('after'), throwsStateError);
    });

    test('garbage from the server closes the peer instead of throwing', () async {
      final ctl = StreamController<List<int>>();
      final peer = JsonRpcPeer(ctl.stream, (_) {});
      final r = peer.request('x');
      ctl.add(ascii.encode('Content-Length: abc\r\n\r\n'));
      await expectLater(r, throwsStateError);
      expect(peer.isClosed, isTrue);
    });
  });

  group('client', () {
    test('initialize, sync, diagnostics, completion', () async {
      final server = FakeServer({
        'initialize': (_) => {
          'capabilities': {
            'completionProvider': {
              'triggerCharacters': ['.'],
            },
            'definitionProvider': true,
          },
        },
        'textDocument/completion': (_) => {
          'isIncomplete': false,
          'items': [
            {'label': 'printf', 'kind': 3, 'sortText': 'b', 'insertTextFormat': 2, 'insertText': r'printf(${1:fmt})'},
            {'label': 'print', 'sortText': 'a'},
          ],
        },
      });
      var killed = false;
      final peer = JsonRpcPeer(server.toClient.stream, server.fromClient);
      final c = LspClient(peer, rootUri: 'file:///w', languageId: 'c', killProcess: () => killed = true);
      await c.initialize();
      expect(c.isReady, isTrue);
      expect(c.completionTriggers, ['.']);
      expect(c.supportsDefinition, isTrue);
      expect(c.supportsHover, isFalse);
      expect(server.received.map((m) => m['method']), containsAllInOrder(['initialize', 'initialized']));

      c.didOpen('file:///w/a.c', 'int main(){}');
      c.didChange('file:///w/a.c', 'int main(){ x }');
      final change = server.received.last;
      expect(change['method'], 'textDocument/didChange');
      expect(change['params']['textDocument']['version'], 2);
      expect(change['params']['contentChanges'], [
        {'text': 'int main(){ x }'},
      ]);
      c.didChange('file:///w/never-opened.c', 'x');
      expect(
        server.received.last['params']['textDocument']['uri'],
        'file:///w/a.c',
        reason: 'unopened docs are not synced',
      );

      server.send({
        'jsonrpc': '2.0',
        'method': 'textDocument/publishDiagnostics',
        'params': {
          'uri': 'file:///w/a.c',
          'diagnostics': [
            {
              'range': {
                'start': {'line': 0, 'character': 12},
                'end': {'line': 0, 'character': 13},
              },
              'severity': 1,
              'message': "use of undeclared identifier 'x'",
              'source': 'clang',
            },
          ],
        },
      });
      await pumpEventQueue();
      final d = c.diagnostics.value['file:///w/a.c']!.single;
      expect(d.severity, DiagnosticSeverity.error);
      expect(d.range.start.character, 12);

      final items = await c.completion('file:///w/a.c', const LspPosition(0, 3));
      expect(items.map((i) => i.label), ['print', 'printf'], reason: 'sorted by sortText');
      expect(items[1].expand(), ('printf(fmt)', 7));

      c.didClose('file:///w/a.c');
      expect(c.diagnostics.value.containsKey('file:///w/a.c'), isFalse);
      expect(killed, isFalse);
    });

    test('a server that never answers initialize fails cleanly and is killed', () async {
      final ctl = StreamController<List<int>>();
      var killed = false;
      final c = LspClient(
        JsonRpcPeer(ctl.stream, (_) {}),
        rootUri: 'file:///w',
        languageId: 'x',
        killProcess: () => killed = true,
      );
      await expectLater(c.initialize(timeout: const Duration(milliseconds: 50)), throwsA(isA<TimeoutException>()));
      expect(c.state.value, LspState.failed);
      expect(killed, isTrue);
    });
  });

  group('snippets & matching', () {
    CompletionItem snip(String t) =>
        CompletionItem(label: 'x', insertText: t, isSnippet: true, filterText: 'x', sortText: 'x');

    test('placeholders flattened, cursor on first tab stop', () {
      expect(snip(r'for (${1:int i} = 0; $2; $3) {$0}').expand(), ('for (int i = 0; ; ) {}', 5));
      expect(snip('fn \${1:name}(\${2:args}) -> \${3:T} {\n\t\$0\n}').expand(), ('fn name(args) -> T {\n\t\n}', 3));
      expect(snip(r'${1|yes,no|}').expand(), ('yes', 0));
      expect(snip(r'cost: \$5$0').expand(), (r'cost: $5', 8));
      expect(snip(r'nested(${1:a${2:b}c})').expand(), ('nested(abc)', 7));
      expect(snip(r'plain$0').expand(), ('plain', 5));
      expect(
        CompletionItem(label: 'l', insertText: r'a$1', filterText: 'l', sortText: 'l').expand(),
        (r'a$1', 3),
        reason: 'plain-text items are inserted verbatim',
      );
    });

    test('prefix and subsequence matching, case-insensitive', () {
      final item = CompletionItem(
        label: 'getElementById',
        insertText: 'getElementById',
        filterText: 'getElementById',
        sortText: 'a',
      );
      expect(LspPrompt.matches(item, 'getEl'), isTrue);
      expect(LspPrompt.matches(item, 'gebi'), isTrue);
      expect(LspPrompt.matches(item, 'xyz'), isFalse);
      expect(LspPrompt.matches(item, ''), isTrue);
    });
  });
}
