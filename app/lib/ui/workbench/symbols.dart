import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/native_core.dart' show fuzzyScore;
import '../../lsp/lsp_client.dart';
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import '../../l10n.dart';

IconData symbolIcon(int kind) => switch (kind) {
  5 || 23 => Icons.category_outlined, // class, struct
  6 || 9 || 12 => Icons.functions_rounded, // method, constructor, function
  7 || 8 => Icons.label_outline_rounded, // property, field
  10 || 22 => Icons.format_list_numbered_rounded, // enum
  11 => Icons.extension_outlined, // interface
  13 => Icons.data_object_rounded, // variable
  14 => Icons.lock_outline_rounded, // constant
  2 || 3 || 4 => Icons.inventory_2_outlined, // module / namespace / package
  _ => Icons.tag_rounded,
};

Color symbolColor(int kind) => switch (kind) {
  5 || 23 || 11 => const Color(0xFF6FAFBD),
  6 || 9 || 12 => const Color(0xFF56A8F5),
  7 || 8 || 13 => const Color(0xFFC77DBB),
  10 || 22 || 14 => const Color(0xFF2AACB8),
  _ => Ide.textMuted,
};

/// Fuzzy picker over symbols. [load] receives the query: file symbols are
/// loaded once and filtered locally; project symbols are asked to the server.
Future<SymbolItem?> showSymbolPicker(
  BuildContext context, {
  required String title,
  required Future<List<SymbolItem>> Function(String query) load,
  bool serverFiltered = false,
  String Function(SymbolItem)? subtitle,
}) => showDialog<SymbolItem>(
  context: context,
  builder: (_) => _SymbolPicker(title: title, load: load, serverFiltered: serverFiltered, subtitle: subtitle),
);

class _SymbolPicker extends StatefulWidget {
  final String title;
  final Future<List<SymbolItem>> Function(String) load;
  final bool serverFiltered;
  final String Function(SymbolItem)? subtitle;
  const _SymbolPicker({required this.title, required this.load, required this.serverFiltered, this.subtitle});

  @override
  State<_SymbolPicker> createState() => _SymbolPickerState();
}

class _SymbolPickerState extends State<_SymbolPicker> {
  List<SymbolItem> _all = const [];
  List<SymbolItem> _shown = const [];
  String _query = '';
  bool _loading = true;
  String? _error;
  Timer? _debounce;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _fetch('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _fetch(String q) async {
    final gen = ++_gen;
    setState(() => _loading = true);
    try {
      final r = await widget.load(q);
      if (gen != _gen || !mounted) return;
      setState(() {
        _all = r;
        _loading = false;
        _error = null;
        _filter();
      });
    } catch (e) {
      if (gen == _gen && mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  void _filter() {
    if (_query.isEmpty || widget.serverFiltered) {
      _shown = _all.take(300).toList();
      return;
    }
    final scored = <(int, SymbolItem)>[
      for (final s in _all)
        if (fuzzyScore(_query, s.name) case final sc?) (sc, s),
    ]..sort((a, b) => b.$1 - a.$1);
    _shown = scored.take(300).map((e) => e.$2).toList();
  }

  void _changed(String q) {
    _query = q.trim();
    if (widget.serverFiltered) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), () => _fetch(_query));
    } else {
      setState(_filter);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(10, 40, 10, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              autofocus: true,
              onChanged: _changed,
              onSubmitted: (_) => _shown.isEmpty ? null : Navigator.pop(context, _shown.first),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.tag_rounded, size: 20), hintText: widget.title),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, style: const TextStyle(color: Ide.error)),
            ),
          if (!_loading && _error == null && _shown.isEmpty)
            Padding(
              padding: EdgeInsets.all(20),
              child: Text(tr('No symbols', 'Aucun symbole'), style: TextStyle(color: Ide.textFaint)),
            ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _shown.length,
              itemBuilder: (_, i) {
                final s = _shown[i];
                final sub = widget.subtitle?.call(s) ?? s.container;
                return InkWell(
                  onTap: () => Navigator.pop(context, s),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(14.0 + (_query.isEmpty ? s.depth * 14 : 0), 8, 14, 8),
                    child: Row(
                      children: [
                        Icon(symbolIcon(s.kind), size: 17, color: symbolColor(s.kind)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: s.name, style: Ide.code(size: 13.5)),
                                if (sub != null && sub.isNotEmpty)
                                  TextSpan(
                                    text: '  $sub',
                                    style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
                                  ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(symbolKindLabel(s.kind), style: const TextStyle(fontSize: 10.5, color: Ide.textFaint)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A reference with a one-line preview of its source line.
class RefHit {
  final String path; // in the project fs namespace
  final String rel;
  final LspRange range;
  final String preview;
  const RefHit(this.path, this.rel, this.range, this.preview);
}

/// References grouped by file. Returns the picked hit.
Future<RefHit?> showReferences(BuildContext context, String symbol, List<RefHit> hits) {
  final byFile = <String, List<RefHit>>{};
  for (final h in hits) {
    byFile.putIfAbsent(h.rel, () => []).add(h);
  }
  return showModalBottomSheet<RefHit>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: tr('${hits.length} reference${hits.length > 1 ? 's' : ''} to ', '${hits.length} référence${hits.length > 1 ? 's' : ''} à ')),
                  TextSpan(
                    text: symbol,
                    style: Ide.code(size: 15, weight: FontWeight.w700),
                  ),
                  TextSpan(text: tr(' in ${byFile.length} file${byFile.length > 1 ? 's' : ''}', ' dans ${byFile.length} fichier${byFile.length > 1 ? 's' : ''}')),
                ],
              ),
              style: const TextStyle(fontSize: 15),
            ),
          ),
          for (final e in byFile.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: [
                  FileIcon(e.key.split('/').last, size: 15),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.key, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  ),
                  Text('${e.value.length}', style: const TextStyle(fontSize: 12, color: Ide.textFaint)),
                ],
              ),
            ),
            for (final h in e.value)
              InkWell(
                onTap: () => Navigator.pop(ctx, h),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(40, 6, 16, 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 38,
                        child: Text('${h.range.start.line + 1}', style: Ide.code(size: 11, color: Ide.textFaint)),
                      ),
                      Expanded(
                        child: Text(
                          h.preview.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Ide.code(size: 12, color: Ide.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    ),
  );
}
