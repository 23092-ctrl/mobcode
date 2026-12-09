import 'package:re_highlight/re_highlight.dart';

import '../ui/highlight.dart';
import 'lsp_client.dart';
import 'snippets.dart';
import '../l10n.dart';

/// Completion that works for every language with nothing installed:
/// language keywords/types/built-ins (taken from the highlight grammar),
/// identifiers already written in the open files, and language snippets.
/// When a language server runs, its semantic items come first and these
/// complete them.

// LSP CompletionItemKind values used for local items.
const _kKeyword = 14;
const _kSnippet = 15;
const _kText = 1;
const _kClass = 7; // types
const _kFunction = 3; // built-ins

final _keywordCache = <String, List<CompletionItem>>{};

/// Keywords, types, built-ins and literals of a highlight grammar.
List<CompletionItem> grammarKeywords(String? highlightId) {
  if (highlightId == null) return const [];
  return _keywordCache.putIfAbsent(highlightId, () {
    final mode = highlightModes[highlightId];
    if (mode == null) return const [];
    final found = <String, int>{}; // word -> kind
    final seen = <Mode>{};

    void addWords(Object? value, int kind) {
      final words = switch (value) {
        final String s => s.split(RegExp(r'\s+')),
        final List l => l.whereType<String>(),
        _ => const <String>[],
      };
      for (final raw in words) {
        // "foo|0" relevance suffixes in highlight.js keyword lists.
        final w = raw.split('|').first.trim();
        if (w.length >= 2 && RegExp(r'^[A-Za-z_@#$][\w$-]*$').hasMatch(w)) found.putIfAbsent(w, () => kind);
      }
    }

    void walk(Object? m, int depth) {
      if (m is! Mode || depth > 12 || !seen.add(m)) return;
      final kw = m.keywords;
      if (kw is String) addWords(kw, _kKeyword);
      if (kw is Map) {
        kw.forEach((k, v) {
          if (k == r'$pattern') return;
          addWords(v, switch (k) {
            'type' => _kClass,
            'built_in' => _kFunction,
            _ => _kKeyword,
          });
        });
      }
      addWords(m.beginKeywords, _kKeyword);
      for (final c in [m.contains, m.variants]) {
        if (c is List) {
          for (final x in c) {
            walk(x, depth + 1);
          }
        }
      }
      walk(m.starts, depth + 1);
      m.refs?.values.forEach((r) => walk(r, depth + 1));
    }

    walk(mode, 0);
    return [
      for (final MapEntry(key: w, value: kind) in found.entries)
        CompletionItem(label: w, kind: kind, insertText: w, filterText: w, sortText: '3$w', detail: _kindName(kind)),
    ];
  });
}

String _kindName(int kind) => switch (kind) {
  _kClass => 'type',
  _kFunction => tr('built-in', 'intégré'),
  _ => tr('keyword', 'mot-clé'),
};

final _identifier = RegExp(r'[A-Za-z_$][A-Za-z0-9_$]{2,}');

/// Identifiers in [texts] (open documents), most frequent first.
List<CompletionItem> documentWords(Iterable<String> texts, {int limit = 4000}) {
  final counts = <String, int>{};
  for (final t in texts) {
    // Bounded: very large files contribute their first 400 KB.
    final slice = t.length > 400000 ? t.substring(0, 400000) : t;
    for (final m in _identifier.allMatches(slice)) {
      final w = m.group(0)!;
      counts[w] = (counts[w] ?? 0) + 1;
    }
  }
  final words = counts.entries.toList()..sort((a, b) => b.value - a.value);
  return [
    for (final e in words.take(limit))
      CompletionItem(
        label: e.key,
        kind: _kText,
        insertText: e.key,
        filterText: e.key,
        sortText: '4${e.key}',
        detail: tr('in the code', 'dans le code'),
      ),
  ];
}

/// Keywords for languages whose highlight grammar is borrowed from another
/// language (GDScript uses Python's, Zig uses Rust's) or has none to offer.
const _extraKeywords = <String, String>{
  'gdscript':
      'func var const extends class_name signal enum static onready export await preload load '
      'match self super yield tool setget Vector2 Vector3 Color Node Node2D Node3D '
      'CharacterBody2D CharacterBody3D RigidBody2D Area2D Sprite2D Input Engine '
      '_ready _process _physics_process _input _unhandled_input queue_free get_node emit_signal',
  'zig':
      'const var fn pub comptime struct enum union error defer errdefer try catch orelse '
      'return if else while for switch break continue unreachable test usingnamespace '
      'anytype anyerror anyopaque void bool noreturn type u8 u16 u32 u64 usize i8 i16 i32 i64 isize '
      'f32 f64 null undefined true false @import @as @intCast @sizeOf @TypeOf',
  'terraform':
      'resource data variable output locals module provider terraform required_providers backend '
      'count for_each depends_on lifecycle dynamic content source version default type '
      'description sensitive string number bool list map object set any null true false',
  'gdshader':
      'shader_type render_mode uniform varying const void bool int float vec2 vec3 vec4 mat2 mat3 mat4 '
      'sampler2D if else for while return discard spatial canvas_item particles sky fog '
      'vertex fragment light VERTEX UV COLOR ALBEDO NORMAL TIME TEXTURE ALPHA ROUGHNESS METALLIC '
      'texture mix clamp smoothstep step length normalize dot cross sin cos',
  'godot-resource':
      'gd_scene gd_resource ext_resource sub_resource node connection type path id uid parent '
      'script resource_name instance groups',
  'http':
      'GET POST PUT PATCH DELETE HEAD OPTIONS HTTP/1.1 Accept Accept-Language Authorization Bearer Basic '
      'Cache-Control Content-Type Content-Length Cookie Origin Referer User-Agent X-Requested-With X-API-Key '
      'application/json application/x-www-form-urlencoded multipart/form-data text/plain text/html',
  'cobol':
      'IDENTIFICATION DIVISION PROGRAM-ID ENVIRONMENT DATA PROCEDURE WORKING-STORAGE SECTION LINKAGE FILE-CONTROL '
      'PIC PICTURE VALUE DISPLAY ACCEPT MOVE TO COMPUTE ADD SUBTRACT MULTIPLY DIVIDE GIVING IF ELSE END-IF '
      'PERFORM UNTIL VARYING END-PERFORM EVALUATE WHEN END-EVALUATE STOP RUN CALL USING OPEN CLOSE READ WRITE '
      'FD SELECT ASSIGN COPY REDEFINES OCCURS INITIALIZE STRING UNSTRING INSPECT GOBACK',
  'lean':
      'def theorem lemma example structure class instance inductive where fun match with by intro intros apply exact '
      'rfl simp omega decide induction cases rcases obtain have show calc namespace section end open import variable '
      'universe Type Prop Sort Nat Int List Option IO do return let mut if then else for in unless macro syntax '
      'deriving Repr DecidableEq noncomputable partial private protected sorry',
  'prolog':
      'is not true fail repeat findall bagof setof assert asserta assertz retract atom number var nonvar '
      'functor arg copy_term atom_codes atom_chars number_codes append member length nth0 nth1 reverse msort '
      'format write writeln nl halt consult use_module module dynamic discontiguous initialization catch throw',
  'toml': 'true false',
  'properties': 'true false',
  'latex':
      r'\documentclass \usepackage \begin \end \section \subsection \chapter \label \ref \cite '
      r'\textbf \textit \emph \item \includegraphics \caption \title \author \maketitle '
      r'\frac \sum \int \sqrt document itemize enumerate figure table equation align',
};

/// Keyword items for a language: its grammar's, plus [_extraKeywords].
List<CompletionItem> languageKeywords(String? languageId, String? highlightId) {
  final extra = _extraKeywords[languageId];
  if (extra == null) return grammarKeywords(highlightId);
  return _keywordCache.putIfAbsent('lang:$languageId', () {
    final seen = <String>{};
    return [
      for (final w in extra.split(' '))
        if (w.isNotEmpty && seen.add(w))
          CompletionItem(label: w, kind: _kKeyword, insertText: w, filterText: w, sortText: '3$w', detail: tr('keyword', 'mot-clé')),
      for (final i in grammarKeywords(highlightId))
        if (seen.add(i.label)) i,
    ];
  });
}

/// Snippets of a language plugin (`for`, `if`, `class`, `main`…).
List<CompletionItem> languageSnippets(String? languageId) => [
  for (final s in snippetsFor(languageId))
    CompletionItem(
      label: s.prefix,
      kind: _kSnippet,
      insertText: s.body,
      isSnippet: true,
      filterText: s.prefix,
      sortText: '2${s.prefix}',
      detail: s.description,
    ),
];

/// Merges server and local items for the typed [input]: server items keep
/// their order and win on duplicates; local items are added after, prefix
/// matches before fuzzy ones; the word being typed itself is never offered.
List<CompletionItem> mergeCompletions({
  required String input,
  required List<CompletionItem> server,
  required List<CompletionItem> local,
  required bool Function(CompletionItem, String) matches,
  int limit = 60,
}) {
  final out = <CompletionItem>[];
  final labels = <String>{};
  for (final i in server) {
    if (!matches(i, input)) continue;
    if (labels.add(i.label.trim())) out.add(i);
    if (out.length >= limit) return out;
  }
  if (input.isEmpty) return out;
  final lower = input.toLowerCase();
  final prefix = <CompletionItem>[];
  final fuzzy = <CompletionItem>[];
  for (final i in local) {
    if (i.label == input || labels.contains(i.label)) continue;
    final f = i.filterText.toLowerCase();
    if (f.startsWith(lower)) {
      prefix.add(i);
    } else if (input.length >= 3 && matches(i, input)) {
      fuzzy.add(i);
    }
  }
  int byKindThenLength(CompletionItem a, CompletionItem b) {
    final s = a.sortText[0].compareTo(b.sortText[0]);
    return s != 0 ? s : a.label.length - b.label.length;
  }

  prefix.sort(byKindThenLength);
  fuzzy.sort(byKindThenLength);
  for (final i in [...prefix, ...fuzzy]) {
    if (labels.add(i.label)) out.add(i);
    if (out.length >= limit) break;
  }
  return out;
}
