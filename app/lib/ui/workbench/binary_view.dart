import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_services.dart';
import '../../plugins/plugin.dart';
import '../theme/ide_theme.dart';
import '../widgets/ide_widgets.dart';
import '../../l10n.dart';

/// What a file is, from its first bytes (and extension for images).
enum FileKind { text, image, binary }

const _imageExt = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico'};

FileKind sniffFile(String path, Uint8List head) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  if (_imageExt.contains(ext)) return FileKind.image;
  if (ext == 'svg') return FileKind.text;
  // Text files never contain NUL; UTF-16 files are rare in projects.
  final n = head.length < 8000 ? head.length : 8000;
  for (var i = 0; i < n; i++) {
    if (head[i] == 0) return FileKind.binary;
  }
  return FileKind.text;
}

/// Human name of a binary format from its magic number.
String describeMagic(Uint8List b) {
  bool at(int o, List<int> m) {
    if (b.length < o + m.length) return false;
    for (var i = 0; i < m.length; i++) {
      if (b[o + i] != m[i]) return false;
    }
    return true;
  }

  if (at(0, [0x7f, 0x45, 0x4c, 0x46])) {
    final bits = b.length > 4 && b[4] == 2 ? '64 bits' : '32 bits';
    final type = b.length > 17 ? {1: 'objet', 2: tr('executable', 'exécutable'), 3: tr('PIE executable / library', 'exécutable PIE / bibliothèque'), 4: 'core dump'}[b[16]] : null;
    final machine = b.length > 19
        ? {0x03: 'x86', 0x28: 'ARM', 0x3e: 'x86-64', 0xb7: 'AArch64', 0xf3: 'RISC-V', 0x53: 'AVR', 0x08: 'MIPS'}[b[18] | (b[19] << 8)]
        : null;
    return ['ELF $bits', ?machine, ?type].join(' · ');
  }
  if (at(0, [0x4d, 0x5a])) return 'Windows PE (MZ)';
  if (at(0, [0x64, 0x65, 0x78, 0x0a])) return 'Dalvik DEX (Android)';
  if (at(0, [0x50, 0x4b, 0x03, 0x04])) return 'Archive ZIP (APK, JAR, AAR, IPA…)';
  if (at(0, [0xcf, 0xfa, 0xed, 0xfe]) || at(0, [0xce, 0xfa, 0xed, 0xfe])) return 'Mach-O';
  if (at(0, [0xca, 0xfe, 0xba, 0xbe])) return 'Classe Java / Mach-O universel';
  if (at(0, [0x00, 0x61, 0x73, 0x6d])) return 'WebAssembly';
  if (at(0, [0x1f, 0x8b])) return 'gzip';
  if (at(0, [0x25, 0x50, 0x44, 0x46])) return 'PDF';
  if (at(0, [0x53, 0x51, 0x4c, 0x69, 0x74, 0x65])) return 'Base SQLite';
  if (at(0, [0x3a])) return 'Intel HEX (texte)';
  return tr('Binary', 'Binaire');
}

String _hex(int v, int w) => v.toRadixString(16).padLeft(w, '0');

/// One line of a hex dump: offset, 16 bytes, ASCII column.
String hexLine(Uint8List b, int offset) {
  final end = (offset + 16).clamp(0, b.length);
  final hex = StringBuffer();
  final ascii = StringBuffer();
  for (var i = offset; i < offset + 16; i++) {
    if (i < end) {
      hex.write('${_hex(b[i], 2)} ');
      ascii.writeCharCode(b[i] >= 0x20 && b[i] < 0x7f ? b[i] : 0x2e);
    } else {
      hex.write('   ');
    }
    if (i == offset + 7) hex.write(' ');
  }
  return '${_hex(offset, 8)}  $hex $ascii';
}

/// File-scope tasks that make sense on a binary (reverse engineering tools).
List<(PluginManifest, TaskSpec)> binaryTasks(String path) {
  final lower = path.toLowerCase();
  final isApk = lower.endsWith('.apk') || lower.endsWith('.dex') || lower.endsWith('.aab');
  const order = ['binary-analysis', 'radare2', 'apk-reverse', 'adb', 'gdb-gef', 'upx', 'yara', 'esp32'];
  final reg = AppServices.instance.registry;
  return [
    for (final id in order)
      if (reg[id] case final m?)
        if (id != 'apk-reverse' || isApk)
          if (id != 'adb' || isApk)
            for (final t in m.tasks)
              if (t.scope == 'file') (m, t),
  ];
}

/// Read-only hex viewer with format detection and one-tap analysis.
class HexViewScreen extends StatefulWidget {
  final String name;
  final String path;
  final Uint8List bytes;
  final int totalSize;
  final void Function(PluginManifest plugin, TaskSpec task) onRun;

  const HexViewScreen({
    super.key,
    required this.name,
    required this.path,
    required this.bytes,
    required this.totalSize,
    required this.onRun,
  });

  @override
  State<HexViewScreen> createState() => _HexViewScreenState();
}

class _HexViewScreenState extends State<HexViewScreen> {
  final _scroll = ScrollController();
  static const _rowHeight = 18.0;

  int get _rows => (widget.bytes.length + 15) ~/ 16;

  Future<void> _goto() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Go to offset', 'Aller à l\'offset')),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(hintText: tr('0x1a40 or 6720', '0x1a40 ou 6720')),
          onSubmitted: (s) => Navigator.pop(ctx, s),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Go', 'Aller')))],
      ),
    );
    if (v == null) return;
    final t = v.trim().toLowerCase();
    final off = t.startsWith('0x') ? int.tryParse(t.substring(2), radix: 16) : int.tryParse(t);
    if (off == null || off < 0 || off >= widget.bytes.length) return;
    _scroll.jumpTo(((off ~/ 16) * _rowHeight).clamp(0, _scroll.position.maxScrollExtent));
  }

  Future<void> _findText() async {
    final c = TextEditingController();
    final q = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Find text', 'Chercher du texte')),
        content: TextField(controller: c, autofocus: true, onSubmitted: (s) => Navigator.pop(ctx, s)),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Chercher'))],
      ),
    );
    if (q == null || q.isEmpty) return;
    final needle = q.codeUnits;
    final b = widget.bytes;
    for (var i = 0; i + needle.length <= b.length; i++) {
      var ok = true;
      for (var j = 0; j < needle.length && ok; j++) {
        ok = b[i + j] == needle[j];
      }
      if (ok) {
        _scroll.jumpTo(((i ~/ 16) * _rowHeight).clamp(0, _scroll.position.maxScrollExtent));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Found at 0x${_hex(i, 1)}', 'Trouvé à 0x${_hex(i, 1)}'))));
        }
        return;
      }
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Not found', 'Introuvable'))));
  }

  void _analyze() {
    final tasks = binaryTasks(widget.path);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(tr('Analyze this file', 'Analyser ce fichier'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            for (final (m, t) in tasks)
              ListTile(
                dense: true,
                leading: PluginIcon(m, size: 28),
                title: Text(t.label),
                subtitle: Text(m.name, style: const TextStyle(fontSize: 12, color: Ide.textFaint)),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                  widget.onRun(m, t);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = describeMagic(widget.bytes);
    final truncated = widget.totalSize > widget.bytes.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: tr('Find text', 'Chercher du texte'), onPressed: _findText, icon: const Icon(Icons.search_rounded)),
          IconButton(tooltip: tr('Go to offset', 'Aller à l\'offset'), onPressed: _goto, icon: const Icon(Icons.my_location_rounded)),
          IconButton(
            tooltip: tr('Copy visible dump', 'Copier le dump visible'),
            onPressed: () {
              final b = StringBuffer();
              for (var r = 0; r < _rows && r < 4096; r++) {
                b.writeln(hexLine(widget.bytes, r * 16));
              }
              Clipboard.setData(ClipboardData(text: b.toString()));
            },
            icon: const Icon(Icons.copy_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _analyze,
        icon: const Icon(Icons.biotech_rounded),
        label: Text(tr('Analyze', 'Analyser')),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: Ide.panel,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Pill(kind, color: Ide.accent, icon: Icons.memory_rounded),
                Pill(_size(widget.totalSize), icon: Icons.data_usage_rounded),
                if (truncated) Pill(tr('${_size(widget.bytes.length)} shown', '${_size(widget.bytes.length)} affichés'), color: Ide.warning),
              ],
            ),
          ),
          Expanded(
            child: Scrollbar(
              controller: _scroll,
              interactive: true,
              thumbVisibility: true,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 600,
                  child: ListView.builder(
                    controller: _scroll,
                    itemExtent: _rowHeight,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    itemCount: _rows,
                    itemBuilder: (_, r) => Text(
                      hexLine(widget.bytes, r * 16),
                      style: Ide.code(size: 12.5, color: r.isEven ? Ide.text : Ide.textMuted),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _size(int n) => n < 1024
    ? '$n o'
    : n < 1024 * 1024
    ? '${(n / 1024).toStringAsFixed(1)} Ko'
    : '${(n / 1024 / 1024).toStringAsFixed(1)} Mo';

/// Image assets (game sprites, icons, screenshots).
class ImageViewScreen extends StatelessWidget {
  final String name;
  final Uint8List bytes;
  const ImageViewScreen({super.key, required this.name, required this.bytes});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
    backgroundColor: const Color(0xFF1B1C1F),
    body: InteractiveViewer(
      maxScale: 16,
      child: Center(
        child: Image.memory(
          bytes,
          filterQuality: FilterQuality.none, // pixel art stays crisp when zoomed
          errorBuilder: (_, _, _) => EmptyState(
            icon: Icons.broken_image_outlined,
            title: tr('Unreadable image', 'Image illisible'),
            message: tr('Unsupported format.', 'Format non pris en charge.'),
          ),
        ),
      ),
    ),
  );
}
