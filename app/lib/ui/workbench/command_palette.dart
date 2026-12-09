import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/native_core.dart' show fuzzyScore;
import '../theme/ide_theme.dart';
import '../widgets/file_icon.dart';
import '../../l10n.dart';

class IdeCommand {
  final String id;
  final String title;
  final IconData icon;
  final String? shortcut;
  final String? category;
  final FutureOr<void> Function() run;
  final bool Function()? enabled;

  const IdeCommand(this.id, this.title, this.icon, this.run, {this.shortcut, this.category, this.enabled});

  bool get isEnabled => enabled?.call() ?? true;
  String get label => category == null ? title : '$category : $title';
}

sealed class PaletteResult {}

class RunCommand extends PaletteResult {
  final IdeCommand command;
  RunCommand(this.command);
}

class OpenFile extends PaletteResult {
  final String relativePath;
  OpenFile(this.relativePath);
}

/// VS Code-style palette: one field for commands and files. Starting the
/// query with `>` restricts to commands, `:` jumps to a line.
Future<PaletteResult?> showCommandPalette(
  BuildContext context, {
  required List<IdeCommand> commands,
  required Future<List<String>> Function(String query) files,
  String initial = '',
  void Function(int line)? goToLine,
}) => showGeneralDialog<PaletteResult>(
  context: context,
  barrierDismissible: true,
  barrierLabel: tr('Close', 'Fermer'),
  barrierColor: Colors.black54,
  transitionDuration: const Duration(milliseconds: 140),
  pageBuilder: (_, _, _) => _Palette(commands: commands, files: files, initial: initial, goToLine: goToLine),
  transitionBuilder: (_, anim, _, child) => FadeTransition(
    opacity: anim,
    child: SlideTransition(
      position: Tween(begin: const Offset(0, -0.03), end: Offset.zero).animate(anim),
      child: child,
    ),
  ),
);

class _Palette extends StatefulWidget {
  final List<IdeCommand> commands;
  final Future<List<String>> Function(String query) files;
  final String initial;
  final void Function(int line)? goToLine;
  const _Palette({required this.commands, required this.files, required this.initial, this.goToLine});

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  late final _q = TextEditingController(text: widget.initial);
  List<String> _files = const [];
  Timer? _debounce;
  int _gen = 0;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _q.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  String get _query => _q.text;
  bool get _commandsOnly => _query.startsWith('>');
  bool get _lineMode => _query.startsWith(':');

  void _changed() {
    setState(() => _selected = 0);
    _debounce?.cancel();
    if (_commandsOnly || _lineMode) {
      setState(() => _files = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 150), () async {
      final gen = ++_gen;
      final r = await widget.files(_query.trim());
      if (gen == _gen && mounted) setState(() => _files = r.take(_query.trim().isEmpty ? 8 : 40).toList());
    });
  }

  List<IdeCommand> get _matchedCommands {
    final q = (_commandsOnly ? _query.substring(1) : _query).trim();
    final enabled = widget.commands.where((c) => c.isEnabled);
    if (q.isEmpty) return enabled.toList();
    final scored = <(int, IdeCommand)>[
      for (final c in enabled)
        if (fuzzyScore(q, c.label) case final s?) (s, c),
    ]..sort((a, b) => b.$1 - a.$1);
    return scored.map((e) => e.$2).toList();
  }

  void _submit(List<Object> items) {
    if (_lineMode) {
      final n = int.tryParse(_query.substring(1).trim());
      if (n != null && widget.goToLine != null) {
        Navigator.pop(context);
        widget.goToLine!(n - 1);
      }
      return;
    }
    if (items.isEmpty) return;
    _choose(items[_selected.clamp(0, items.length - 1)]);
  }

  void _choose(Object item) => Navigator.pop(context, item is IdeCommand ? RunCommand(item) : OpenFile(item as String));

  @override
  Widget build(BuildContext context) {
    final commands = _matchedCommands;
    // Files first when searching a name; commands first when browsing.
    final searching = _query.trim().isNotEmpty && !_commandsOnly;
    final items = <Object>[
      if (!_lineMode) ...(searching ? [..._files, ...commands] : [...commands, ..._files]),
    ];
    final media = MediaQuery.of(context);
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, 8, 10, media.viewInsets.bottom + 10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Material(
              color: Ide.panel,
              elevation: 12,
              shadowColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Ide.divider),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: TextField(
                      controller: _q,
                      autofocus: true,
                      style: const TextStyle(fontSize: 15),
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _submit(items),
                      decoration: InputDecoration(
                        prefixIcon: Icon(_lineMode ? Icons.format_list_numbered : Icons.search, size: 20),
                        hintText: tr('File, command (>) or line (:)', 'Fichier, commande (>) ou ligne (:)'),
                      ),
                    ),
                  ),
                  if (_lineMode)
                    ListTile(
                      leading: const Icon(Icons.keyboard_return),
                      title: Text(tr('Go to line ${_query.substring(1).trim()}', 'Aller à la ligne ${_query.substring(1).trim()}')),
                      onTap: () => _submit(items),
                    ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 6),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final it = items[i];
                        final selected = i == _selected;
                        return _PaletteRow(item: it, selected: selected, onTap: () => _choose(it));
                      },
                    ),
                  ),
                  const Divider(),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        _Hint('>', tr('commands', 'commandes')),
                        SizedBox(width: 14),
                        _Hint(':', tr('line', 'ligne')),
                        Spacer(),
                        Text('Ctrl+Maj+P', style: TextStyle(fontSize: 11, color: Ide.textFaint)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final String key_;
  final String label;
  const _Hint(this.key_, this.label);
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: Ide.panelHigh, borderRadius: BorderRadius.circular(4)),
        child: Text(key_, style: Ide.code(size: 11)),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontSize: 11, color: Ide.textFaint)),
    ],
  );
}

class _PaletteRow extends StatelessWidget {
  final Object item;
  final bool selected;
  final VoidCallback onTap;
  const _PaletteRow({required this.item, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final Widget leading;
    final Widget title;
    Widget? trailing;
    if (item case final IdeCommand c) {
      leading = Icon(c.icon, size: 18, color: Ide.textMuted);
      title = Text.rich(
        TextSpan(
          children: [
            if (c.category != null)
              TextSpan(
                text: '${c.category} : ',
                style: const TextStyle(color: Ide.textFaint),
              ),
            TextSpan(text: c.title),
          ],
        ),
      );
      if (c.shortcut != null) {
        trailing = Text(c.shortcut!, style: const TextStyle(fontSize: 11, color: Ide.textFaint));
      }
    } else {
      final path = item as String;
      final slash = path.lastIndexOf('/');
      leading = FileIcon(slash < 0 ? path : path.substring(slash + 1));
      title = Text.rich(
        TextSpan(
          children: [
            TextSpan(text: slash < 0 ? path : path.substring(slash + 1)),
            if (slash >= 0)
              TextSpan(
                text: '  ${path.substring(0, slash)}',
                style: const TextStyle(color: Ide.textFaint, fontSize: 12),
              ),
          ],
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 42,
        color: selected ? Ide.accentSoft : null,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            SizedBox(width: 22, child: Center(child: leading)),
            const SizedBox(width: 12),
            Expanded(
              child: DefaultTextStyle.merge(
                style: const TextStyle(fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: title,
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
