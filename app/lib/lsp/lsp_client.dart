import 'dart:async';

import 'package:flutter/foundation.dart';

import 'jsonrpc.dart';
import '../l10n.dart';

/// LSP positions are 0-based line + UTF-16 code unit offset, which is exactly
/// what Dart strings and re_editor offsets use — no conversion needed.
class LspPosition {
  final int line;
  final int character;
  const LspPosition(this.line, this.character);
  Map<String, int> toJson() => {'line': line, 'character': character};
  static LspPosition fromJson(Map<String, dynamic> j) =>
      LspPosition((j['line'] as num).toInt(), (j['character'] as num).toInt());
}

class LspRange {
  final LspPosition start;
  final LspPosition end;
  const LspRange(this.start, this.end);
  static LspRange fromJson(Map<String, dynamic> j) => LspRange(
    LspPosition.fromJson(j['start'] as Map<String, dynamic>),
    LspPosition.fromJson(j['end'] as Map<String, dynamic>),
  );
  Map<String, Object> toJson() => {'start': start.toJson(), 'end': end.toJson()};
}

enum DiagnosticSeverity { error, warning, information, hint }

class Diagnostic {
  final LspRange range;
  final DiagnosticSeverity severity;
  final String message;
  final String? source;
  final String? code;

  /// The server's own JSON, sent back verbatim when asking for quick fixes.
  final Map<String, dynamic>? raw;
  const Diagnostic(this.range, this.severity, this.message, {this.source, this.code, this.raw});

  static Diagnostic fromJson(Map<String, dynamic> j) {
    final sev = (j['severity'] as num?)?.toInt() ?? 1;
    return Diagnostic(
      LspRange.fromJson(j['range'] as Map<String, dynamic>),
      DiagnosticSeverity.values[(sev - 1).clamp(0, 3)],
      '${j['message']}',
      source: j['source'] as String?,
      code: j['code']?.toString(),
      raw: j,
    );
  }
}

/// A quick fix or refactoring proposed by the server.
class CodeAction {
  final String title;
  final String? kind;
  final bool isPreferred;
  final WorkspaceEdit? edit;
  final Map<String, dynamic>? command; // {command, arguments}
  final Map<String, dynamic> raw;
  const CodeAction(this.title, {this.kind, this.isPreferred = false, this.edit, this.command, required this.raw});

  bool get isQuickFix => kind == null || kind!.startsWith('quickfix');

  static CodeAction fromJson(Map<String, dynamic> j) {
    // A bare Command (older servers) has `command` as a string.
    if (j['command'] is String) return CodeAction('${j['title']}', command: j, raw: j);
    return CodeAction(
      '${j['title']}',
      kind: j['kind'] as String?,
      isPreferred: j['isPreferred'] == true,
      edit: j['edit'] == null ? null : parseWorkspaceEdit(j['edit']),
      command: j['command'] as Map<String, dynamic>?,
      raw: j,
    );
  }
}

/// Parameter hints for the call around the cursor.
class SignatureHelp {
  final String label;

  /// Active parameter as a range inside [label] (null when unknown).
  final int? activeStart, activeEnd;
  final String? documentation;
  final int index, count; // which overload, out of how many
  const SignatureHelp(this.label, {this.activeStart, this.activeEnd, this.documentation, this.index = 0, this.count = 1});
}

/// A symbol (outline entry or project-wide search result).
class SymbolItem {
  final String name;
  final int kind; // LSP SymbolKind
  final String? detail;
  final String uri;
  final LspRange range;
  final int depth; // nesting level in the outline
  final String? container;
  const SymbolItem(this.name, this.kind, this.uri, this.range, {this.detail, this.depth = 0, this.container});
}

/// Text edits per document URI (result of a rename).
typedef WorkspaceEdit = Map<String, List<(LspRange, String)>>;

class Location {
  final String uri;
  final LspRange range;
  const Location(this.uri, this.range);
}

class CompletionItem {
  final String label;
  final int kind;
  final String? detail;
  final String insertText;
  final bool isSnippet;
  final String filterText;
  final String sortText;

  const CompletionItem({
    required this.label,
    this.kind = 0,
    this.detail,
    required this.insertText,
    this.isSnippet = false,
    required this.filterText,
    required this.sortText,
  });

  static CompletionItem fromJson(Map<String, dynamic> j) {
    final label = '${j['label']}';
    final edit = j['textEdit'];
    final newText = edit is Map ? edit['newText'] as String? : null;
    return CompletionItem(
      label: label,
      kind: (j['kind'] as num?)?.toInt() ?? 0,
      detail: j['detail'] as String?,
      insertText: newText ?? (j['insertText'] as String?) ?? label,
      isSnippet: j['insertTextFormat'] == 2,
      filterText: (j['filterText'] as String?) ?? label,
      sortText: (j['sortText'] as String?) ?? label,
    );
  }

  /// Text to insert and cursor offset inside it. Snippet placeholders are
  /// flattened (`${1:name}` → `name`, `$1`/`$0` removed); the cursor lands on
  /// the first tab stop, or at the end.
  /// Text to insert and cursor offset inside it (see [expandSelection]).
  (String, int) expand() {
    final (text, start, _) = expandSelection();
    return (text, start);
  }

  /// Snippet expansion: placeholders flattened to their default text,
  /// mirrors (`$1` after `${1:i}`) repeat that text, and the returned range
  /// selects the first tab stop (lowest index > 0, else `$0`, else the end)
  /// so typing replaces it.
  (String, int, int) expandSelection() {
    if (!isSnippet) return (insertText, insertText.length, insertText.length);
    final values = <int, String>{};
    final stops = <int, (int, int)>{};
    final out = StringBuffer();

    void parse(String s) {
      var i = 0;
      while (i < s.length) {
        final c = s[i];
        if (c == r'\' && i + 1 < s.length) {
          out.write(s[i + 1]);
          i += 2;
        } else if (c == r'$' && i + 1 < s.length && s[i + 1] == '{') {
          final close = _matchingBrace(s, i + 1);
          final inner = s.substring(i + 2, close < 0 ? s.length : close);
          final colon = inner.indexOf(':');
          final pipe = inner.indexOf('|');
          final head = colon >= 0 ? inner.substring(0, colon) : (pipe >= 0 ? inner.substring(0, pipe) : inner);
          final n = int.tryParse(head);
          final begin = out.length;
          if (colon >= 0) {
            parse(inner.substring(colon + 1));
          } else if (pipe >= 0) {
            out.write(inner.substring(pipe + 1).split(',').first.replaceAll('|', ''));
          } else if (n != null && values.containsKey(n)) {
            out.write(values[n]);
          }
          if (n != null) {
            final text = out.toString().substring(begin);
            values.putIfAbsent(n, () => text);
            stops.putIfAbsent(n, () => (begin, out.length));
          }
          i = close < 0 ? s.length : close + 1;
        } else if (c == r'$' && i + 1 < s.length && _isDigit(s[i + 1])) {
          var j = i + 1;
          while (j < s.length && _isDigit(s[j])) {
            j++;
          }
          final n = int.parse(s.substring(i + 1, j));
          final begin = out.length;
          out.write(values[n] ?? '');
          stops.putIfAbsent(n, () => (begin, out.length));
          i = j;
        } else {
          out.write(c);
          i++;
        }
      }
    }

    parse(insertText);
    final text = out.toString();
    final positive = stops.keys.where((k) => k > 0).toList()..sort();
    final stop = positive.isNotEmpty ? stops[positive.first]! : (stops[0] ?? (text.length, text.length));
    return (text, stop.$1, stop.$2);
  }

  static bool _isDigit(String c) => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;

  static int _matchingBrace(String s, int open) {
    var depth = 0;
    for (var i = open; i < s.length; i++) {
      if (s[i] == r'\') {
        i++;
      } else if (s[i] == '{') {
        depth++;
      } else if (s[i] == '}' && --depth == 0) {
        return i;
      }
    }
    return -1;
  }
}

enum LspState { starting, ready, failed, stopped }

/// One language server session (one per language per project).
class LspClient {
  final JsonRpcPeer _peer;
  final String rootUri;
  final String languageId;
  final void Function() killProcess;

  /// Diagnostics per document URI. Listeners fire on every publish.
  final diagnostics = ValueNotifier<Map<String, List<Diagnostic>>>({});
  final state = ValueNotifier<LspState>(LspState.starting);
  String? error;

  /// Last stderr lines of the server — shown when it fails to start.
  final log = <String>[];

  final _versions = <String, int>{};
  List<String> completionTriggers = const [];
  bool _supportsDefinition = false;
  bool _supportsHover = false;
  bool _supportsFormatting = false;
  bool _supportsReferences = false;
  bool _supportsRename = false;
  bool _supportsDocSymbols = false;
  bool _supportsWorkspaceSymbols = false;

  /// Sent as `initializationOptions`.
  final Map<String, dynamic>? initOptions;

  LspClient(
    this._peer, {
    required this.rootUri,
    required this.languageId,
    required this.killProcess,
    this.initOptions,
  }) {
    _peer.onRequest = _onServerRequest;
    _peer.notifications.listen((n) {
      final (method, params) = n;
      if (method == 'textDocument/publishDiagnostics' && params is Map<String, dynamic>) {
        final uri = params['uri'] as String;
        final list = ((params['diagnostics'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(Diagnostic.fromJson)
            .toList();
        diagnostics.value = {...diagnostics.value, uri: list};
      } else if (method == 'window/logMessage' && params is Map) {
        addLog('${params['message']}');
      }
    });
    _peer.done.then((_) {
      if (state.value != LspState.failed) state.value = LspState.stopped;
    });
  }

  void addLog(String line) {
    log.add(line);
    if (log.length > 200) log.removeRange(0, log.length - 200);
  }

  bool get isReady => state.value == LspState.ready;

  bool _supportsCodeActions = false, _resolveCodeActions = false;
  bool get supportsCodeActions => _supportsCodeActions;

  /// Characters that open/refresh parameter hints (empty: unsupported).
  List<String> signatureTriggers = const [];

  /// Edits the server pushes itself (`workspace/applyEdit`, after a command).
  void Function(WorkspaceEdit edit)? onApplyEdit;

  Future<List<CodeAction>> codeActions(String uri, LspRange range, List<Diagnostic> diagnostics) async {
    if (!isReady || !_supportsCodeActions) return const [];
    final r = await _peer.request('textDocument/codeAction', {
      'textDocument': {'uri': uri},
      'range': range.toJson(),
      'context': {
        'diagnostics': [for (final d in diagnostics) ?d.raw],
        'triggerKind': 1,
      },
    }, const Duration(seconds: 20));
    final list = [
      for (final a in (r is List ? r : const []).whereType<Map<String, dynamic>>())
        if (a['disabled'] == null) CodeAction.fromJson(a),
    ];
    // Preferred fixes first, then other quick fixes, then refactorings.
    int rank(CodeAction a) => a.isPreferred ? 0 : (a.isQuickFix ? 1 : 2);
    list.sort((a, b) => rank(a) - rank(b));
    return list;
  }

  /// Fills in the edit of a lazily computed action, when the server does that.
  Future<CodeAction> resolve(CodeAction a) async {
    if (a.edit != null || !_resolveCodeActions || a.raw['command'] is String) return a;
    final r = await _peer.request('codeAction/resolve', a.raw, const Duration(seconds: 20));
    return r is Map<String, dynamic> ? CodeAction.fromJson(r) : a;
  }

  Future<void> executeCommand(Map<String, dynamic> command) => _peer.request('workspace/executeCommand', {
    'command': command['command'],
    if (command['arguments'] != null) 'arguments': command['arguments'],
  }, const Duration(seconds: 30));

  Future<SignatureHelp?> signatureHelp(String uri, LspPosition pos) async {
    if (!isReady || signatureTriggers.isEmpty) return null;
    final r = await _peer.request('textDocument/signatureHelp', _at(uri, pos), const Duration(seconds: 5));
    if (r is! Map) return null;
    final sigs = ((r['signatures'] as List?) ?? const []).whereType<Map<String, dynamic>>().toList();
    if (sigs.isEmpty) return null;
    final si = ((r['activeSignature'] as num?)?.toInt() ?? 0).clamp(0, sigs.length - 1);
    final sig = sigs[si];
    final label = '${sig['label']}';
    final params = ((sig['parameters'] as List?) ?? const []).whereType<Map<String, dynamic>>().toList();
    final ap = ((sig['activeParameter'] ?? r['activeParameter']) as num?)?.toInt() ?? 0;
    int? start, end;
    if (ap >= 0 && ap < params.length) {
      final pl = params[ap]['label'];
      if (pl is List && pl.length == 2) {
        start = (pl[0] as num).toInt();
        end = (pl[1] as num).toInt();
      } else if (pl is String && pl.isNotEmpty) {
        final i = label.indexOf(pl, label.indexOf('(') + 1);
        if (i >= 0) {
          start = i;
          end = i + pl.length;
        }
      }
    }
    final doc = sig['documentation'];
    return SignatureHelp(
      label,
      activeStart: start,
      activeEnd: end,
      documentation: doc is String ? doc : (doc is Map ? doc['value'] as String? : null),
      index: si,
      count: sigs.length,
    );
  }
  bool get supportsDefinition => _supportsDefinition;
  bool get supportsHover => _supportsHover;
  bool get supportsFormatting => _supportsFormatting;
  bool get supportsReferences => _supportsReferences;
  bool get supportsRename => _supportsRename;
  bool get supportsDocumentSymbols => _supportsDocSymbols;
  bool get supportsWorkspaceSymbols => _supportsWorkspaceSymbols;

  /// Requests a server may send us. We answer conservatively so servers that
  /// block on them (pyright, jdtls, rust-analyzer) don't hang.
  Object? _onServerRequest(String method, Object? params) {
    switch (method) {
      case 'workspace/configuration':
        final items = (params is Map ? params['items'] as List? : null) ?? const [];
        return List<Object?>.filled(items.length, null);
      case 'window/workDoneProgress/create':
      case 'client/registerCapability':
      case 'client/unregisterCapability':
        return null;
      case 'workspace/applyEdit':
        final edit = params is Map ? parseWorkspaceEdit(params['edit']) : const <String, List<(LspRange, String)>>{};
        final apply = onApplyEdit;
        if (apply == null || edit.isEmpty) return {'applied': false};
        apply(edit);
        return {'applied': true};
      case 'workspace/workspaceFolders':
        return [
          {'uri': rootUri, 'name': rootUri.split('/').last},
        ];
      case 'window/showMessageRequest':
        return null;
    }
    throw JsonRpcError(-32601, 'Method not found: $method');
  }

  Future<void> initialize({Duration timeout = const Duration(seconds: 60)}) async {
    try {
      final result =
          await _peer.request('initialize', {
                'processId': null,
                'rootUri': rootUri,
                'workspaceFolders': [
                  {'uri': rootUri, 'name': rootUri.split('/').last},
                ],
                'clientInfo': {'name': 'MobCode', 'version': '0.1.0'},
                'initializationOptions': ?initOptions,
                'capabilities': {
                  'general': {
                    'positionEncodings': ['utf-16'],
                  },
                  'textDocument': {
                    'synchronization': {'didSave': true, 'dynamicRegistration': false},
                    'publishDiagnostics': {'relatedInformation': false},
                    'completion': {
                      'completionItem': {
                        'snippetSupport': true,
                        'documentationFormat': ['plaintext'],
                      },
                      'contextSupport': true,
                    },
                    'hover': {
                      'contentFormat': ['plaintext', 'markdown'],
                    },
                    'definition': {'linkSupport': false},
                    'formatting': {'dynamicRegistration': false},
                    'references': {'dynamicRegistration': false},
                    'rename': {'prepareSupport': false},
                    'documentSymbol': {'hierarchicalDocumentSymbolSupport': true},
                    'codeAction': {
                      'codeActionLiteralSupport': {
                        'codeActionKind': {
                          'valueSet': [
                            '',
                            'quickfix',
                            'refactor',
                            'refactor.extract',
                            'refactor.inline',
                            'refactor.rewrite',
                            'source',
                            'source.organizeImports',
                            'source.fixAll',
                          ],
                        },
                      },
                      'isPreferredSupport': true,
                      'dataSupport': true,
                      'resolveSupport': {
                        'properties': ['edit'],
                      },
                    },
                    'signatureHelp': {
                      'signatureInformation': {
                        'documentationFormat': ['plaintext', 'markdown'],
                        'parameterInformation': {'labelOffsetSupport': true},
                        'activeParameterSupport': true,
                      },
                      'contextSupport': true,
                    },
                  },
                  'workspace': {
                    'configuration': true,
                    'workspaceFolders': true,
                    'applyEdit': true,
                    'workspaceEdit': {'documentChanges': true},
                    'executeCommand': {'dynamicRegistration': false},
                  },
                  'window': {'workDoneProgress': false},
                },
              }, timeout)
              as Map<String, dynamic>?;
      final caps = (result?['capabilities'] as Map<String, dynamic>?) ?? const {};
      final completion = caps['completionProvider'];
      if (completion is Map) {
        completionTriggers = ((completion['triggerCharacters'] as List?) ?? const []).cast<String>();
      }
      _supportsDefinition = caps['definitionProvider'] != null && caps['definitionProvider'] != false;
      _supportsHover = caps['hoverProvider'] != null && caps['hoverProvider'] != false;
      _supportsFormatting = caps['documentFormattingProvider'] != null && caps['documentFormattingProvider'] != false;
      bool has(String k) => caps[k] != null && caps[k] != false;
      _supportsReferences = has('referencesProvider');
      _supportsRename = has('renameProvider');
      _supportsDocSymbols = has('documentSymbolProvider');
      _supportsWorkspaceSymbols = has('workspaceSymbolProvider');
      final ca = caps['codeActionProvider'];
      _supportsCodeActions = ca != null && ca != false;
      _resolveCodeActions = ca is Map && ca['resolveProvider'] == true;
      final sig = caps['signatureHelpProvider'];
      if (sig is Map) {
        signatureTriggers = [
          ...((sig['triggerCharacters'] as List?) ?? const ['(', ',']).cast<String>(),
          ...((sig['retriggerCharacters'] as List?) ?? const []).cast<String>(),
        ];
      }
      _peer.notify('initialized', {});
      state.value = LspState.ready;
    } catch (e) {
      error = '$e';
      state.value = LspState.failed;
      killProcess();
      rethrow;
    }
  }

  void didOpen(String uri, String text) {
    if (!isReady) return;
    _versions[uri] = 1;
    _peer.notify('textDocument/didOpen', {
      'textDocument': {'uri': uri, 'languageId': languageId, 'version': 1, 'text': text},
    });
  }

  /// Full-document sync. A change without a `range` replaces the whole text
  /// and is valid whatever sync kind (full or incremental) the server chose.
  void didChange(String uri, String text) {
    if (!isReady || !_versions.containsKey(uri)) return;
    final v = _versions[uri] = _versions[uri]! + 1;
    _peer.notify('textDocument/didChange', {
      'textDocument': {'uri': uri, 'version': v},
      'contentChanges': [
        {'text': text},
      ],
    });
  }

  void didSave(String uri, String text) {
    if (!isReady || !_versions.containsKey(uri)) return;
    _peer.notify('textDocument/didSave', {
      'textDocument': {'uri': uri},
      'text': text,
    });
  }

  void didClose(String uri) {
    if (!isReady || _versions.remove(uri) == null) return;
    _peer.notify('textDocument/didClose', {
      'textDocument': {'uri': uri},
    });
    diagnostics.value = {...diagnostics.value}..remove(uri);
  }

  Map<String, Object> _at(String uri, LspPosition pos) => {
    'textDocument': {'uri': uri},
    'position': pos.toJson(),
  };

  Future<List<CompletionItem>> completion(String uri, LspPosition pos, {String? triggerChar}) async {
    if (!isReady) return const [];
    final r = await _peer.request('textDocument/completion', {
      ..._at(uri, pos),
      'context': triggerChar == null ? {'triggerKind': 1} : {'triggerKind': 2, 'triggerCharacter': triggerChar},
    }, const Duration(seconds: 10));
    final raw = r is Map ? (r['items'] as List? ?? const []) : (r is List ? r : const []);
    final items = raw.whereType<Map<String, dynamic>>().map(CompletionItem.fromJson).toList()
      ..sort((a, b) => a.sortText.compareTo(b.sortText));
    return items;
  }

  Future<List<Location>> definition(String uri, LspPosition pos) async {
    if (!isReady || !_supportsDefinition) return const [];
    final r = await _peer.request('textDocument/definition', _at(uri, pos), const Duration(seconds: 15));
    final list = r is List ? r : (r == null ? const [] : [r]);
    return [
      for (final l in list.whereType<Map<String, dynamic>>())
        if (l['uri'] is String)
          Location(l['uri'] as String, LspRange.fromJson(l['range'] as Map<String, dynamic>))
        else if (l['targetUri'] is String)
          Location(l['targetUri'] as String, LspRange.fromJson(l['targetSelectionRange'] as Map<String, dynamic>)),
    ];
  }

  Future<String?> hover(String uri, LspPosition pos) async {
    if (!isReady || !_supportsHover) return null;
    final r = await _peer.request('textDocument/hover', _at(uri, pos), const Duration(seconds: 10));
    if (r is! Map) return null;
    final c = r['contents'];
    String one(Object? x) => x is String ? x : (x is Map ? '${x['value'] ?? ''}' : '');
    final text = c is List ? c.map(one).where((s) => s.isNotEmpty).join('\n\n') : one(c);
    return text.trim().isEmpty ? null : text.trim();
  }

  /// Whole-document formatting: returns the formatted text, or null when the
  /// server proposes no change.
  Future<List<Location>> references(String uri, LspPosition pos) async {
    if (!isReady || !_supportsReferences) return const [];
    final r = await _peer.request('textDocument/references', {
      ..._at(uri, pos),
      'context': {'includeDeclaration': true},
    }, const Duration(seconds: 30));
    return [
      for (final l in (r is List ? r : const []).whereType<Map<String, dynamic>>())
        Location(l['uri'] as String, LspRange.fromJson(l['range'] as Map<String, dynamic>)),
    ];
  }

  /// Rename the symbol at [pos] everywhere; returns the edits to apply.
  Future<WorkspaceEdit> rename(String uri, LspPosition pos, String newName) async {
    if (!isReady || !_supportsRename) return const {};
    final r = await _peer.request('textDocument/rename', {
      ..._at(uri, pos),
      'newName': newName,
    }, const Duration(seconds: 60));
    return parseWorkspaceEdit(r);
  }

  /// Outline of a document, flattened depth-first (handles both the
  /// hierarchical DocumentSymbol and the flat SymbolInformation forms).
  Future<List<SymbolItem>> documentSymbols(String uri) async {
    if (!isReady || !_supportsDocSymbols) return const [];
    final r = await _peer.request('textDocument/documentSymbol', {
      'textDocument': {'uri': uri},
    }, const Duration(seconds: 20));
    final out = <SymbolItem>[];
    void walk(Map<String, dynamic> m, int depth, String? container) {
      final loc = m['location'];
      final range = loc is Map
          ? LspRange.fromJson(loc['range'] as Map<String, dynamic>)
          : LspRange.fromJson((m['selectionRange'] ?? m['range']) as Map<String, dynamic>);
      out.add(
        SymbolItem(
          '${m['name']}',
          (m['kind'] as num?)?.toInt() ?? 0,
          uri,
          range,
          detail: m['detail'] as String?,
          depth: depth,
          container: container ?? m['containerName'] as String?,
        ),
      );
      for (final c in ((m['children'] as List?) ?? const []).whereType<Map<String, dynamic>>()) {
        walk(c, depth + 1, '${m['name']}');
      }
    }

    for (final m in (r is List ? r : const []).whereType<Map<String, dynamic>>()) {
      walk(m, 0, null);
    }
    return out;
  }

  Future<List<SymbolItem>> workspaceSymbols(String query) async {
    if (!isReady || !_supportsWorkspaceSymbols) return const [];
    final r = await _peer.request('workspace/symbol', {'query': query}, const Duration(seconds: 20));
    return [
      for (final m in (r is List ? r : const []).whereType<Map<String, dynamic>>())
        if (m['location'] is Map && (m['location'] as Map)['range'] is Map)
          SymbolItem(
            '${m['name']}',
            (m['kind'] as num?)?.toInt() ?? 0,
            (m['location'] as Map)['uri'] as String,
            LspRange.fromJson((m['location'] as Map)['range'] as Map<String, dynamic>),
            container: m['containerName'] as String?,
          ),
    ];
  }

  Future<String?> format(String uri, String text, {int tabSize = 4, bool insertSpaces = true}) async {
    if (!isReady || !_supportsFormatting) return null;
    final r = await _peer.request('textDocument/formatting', {
      'textDocument': {'uri': uri},
      'options': {'tabSize': tabSize, 'insertSpaces': insertSpaces},
    }, const Duration(seconds: 20));
    if (r is! List || r.isEmpty) return null;
    final edits = r
        .whereType<Map<String, dynamic>>()
        .map((e) => (LspRange.fromJson(e['range'] as Map<String, dynamic>), '${e['newText']}'))
        .toList();
    final out = applyTextEdits(text, edits);
    return out == text ? null : out;
  }

  Future<void> shutdown() async {
    if (_peer.isClosed) return;
    try {
      if (isReady) {
        await _peer.request('shutdown', null, const Duration(seconds: 3));
        _peer.notify('exit');
      }
    } catch (_) {
      // Server already gone or slow: kill below.
    }
    state.value = LspState.stopped;
    _peer.close(tr('stop', 'arrêt'));
    killProcess();
  }
}

/// Applies LSP text edits (non-overlapping, positions in the original text).
String applyTextEdits(String text, List<(LspRange, String)> edits) {
  // Line start offsets in UTF-16 units; LSP lines are split on \n (a \r
  // before it counts as part of the line).
  final starts = <int>[0];
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 10) starts.add(i + 1);
  }
  int offset(LspPosition p) {
    if (p.line >= starts.length) return text.length;
    final lineEnd = p.line + 1 < starts.length ? starts[p.line + 1] - 1 : text.length;
    return (starts[p.line] + p.character).clamp(starts[p.line], lineEnd);
  }

  final sorted = [...edits]..sort((a, b) => offset(b.$1.start).compareTo(offset(a.$1.start)));
  var out = text;
  for (final (range, newText) in sorted) {
    out = out.replaceRange(offset(range.start), offset(range.end), newText);
  }
  return out;
}

/// Parses an LSP WorkspaceEdit (`changes` map or `documentChanges` list).
WorkspaceEdit parseWorkspaceEdit(Object? r) {
  final out = <String, List<(LspRange, String)>>{};
  if (r is! Map) return out;
  void add(String uri, List edits) {
    for (final e in edits.whereType<Map<String, dynamic>>()) {
      out.putIfAbsent(uri, () => []).add((LspRange.fromJson(e['range'] as Map<String, dynamic>), '${e['newText']}'));
    }
  }

  final changes = r['changes'];
  if (changes is Map) {
    changes.forEach((uri, edits) => add(uri as String, edits as List));
  }
  final docChanges = r['documentChanges'];
  if (docChanges is List) {
    for (final dc in docChanges.whereType<Map<String, dynamic>>()) {
      final td = dc['textDocument'];
      if (td is Map && dc['edits'] is List) add(td['uri'] as String, dc['edits'] as List);
      // File creation (e.g. "create class Foo"): an empty edit list creates it.
      if (dc['kind'] == 'create' && dc['uri'] is String) out.putIfAbsent(dc['uri'] as String, () => []);
    }
  }
  return out;
}

/// Short label for an LSP SymbolKind.
String symbolKindLabel(int kind) =>
    {
      2: 'module',
      3: 'namespace',
      4: 'package',
      5: 'class',
      6: tr('method', 'méthode'),
      7: tr('property', 'propriété'),
      8: 'champ',
      9: 'constructeur',
      10: 'enum',
      11: 'interface',
      12: 'fonction',
      13: 'variable',
      14: 'constante',
      22: 'membre enum',
      23: 'struct',
      26: 'type',
    }[kind] ??
    'symbole';
