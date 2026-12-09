import 'package:flutter/material.dart';

import '../theme/ide_theme.dart';

/// Colored, glanceable file-type marks (like an icon theme): a tiny rounded
/// badge with a short label, or a glyph for well-known files.
class FileIcon extends StatelessWidget {
  final String name;
  final bool isDir;
  final bool open;
  final double size;

  const FileIcon(this.name, {super.key, this.isDir = false, this.open = false, this.size = 18});

  static const _byName = <String, (String, int)>{
    'package.json': ('npm', 0xFFCB3837),
    'package-lock.json': ('npm', 0xFFCB3837),
    'pubspec.yaml': ('pub', 0xFF02569B),
    'pubspec.lock': ('pub', 0xFF02569B),
    'cargo.toml': ('crg', 0xFFDEA584),
    'cargo.lock': ('crg', 0xFFDEA584),
    'go.mod': ('mod', 0xFF00ADD8),
    'dockerfile': ('dkr', 0xFF2496ED),
    'docker-compose.yml': ('dkr', 0xFF2496ED),
    'compose.yaml': ('dkr', 0xFF2496ED),
    'makefile': ('mk', 0xFF6D8086),
    'readme.md': ('i', 0xFF519ABA),
    'license': ('§', 0xFFD0BF41),
    '.gitignore': ('git', 0xFFF05032),
    '.env': ('env', 0xFFE5C07B),
    'requirements.txt': ('pip', 0xFF3572A5),
    'manage.py': ('dj', 0xFF0C4B33),
    'tsconfig.json': ('ts', 0xFF3178C6),
    'vite.config.js': ('vt', 0xFF9E7CFF),
    'vite.config.ts': ('vt', 0xFF9E7CFF),
  };

  static const _byExt = <String, (String, int)>{
    'dart': ('dt', 0xFF40C4FF),
    'py': ('py', 0xFF3572A5),
    'js': ('js', 0xFFF1E05A),
    'mjs': ('js', 0xFFF1E05A),
    'cjs': ('js', 0xFFF1E05A),
    'jsx': ('jsx', 0xFF61DAFB),
    'ts': ('ts', 0xFF3178C6),
    'tsx': ('tsx', 0xFF3178C6),
    'rs': ('rs', 0xFFDEA584),
    'go': ('go', 0xFF00ADD8),
    'java': ('jv', 0xFFB07219),
    'kt': ('kt', 0xFFA97BFF),
    'kts': ('kt', 0xFFA97BFF),
    'c': ('c', 0xFF5C8DBC),
    'h': ('h', 0xFF8E96A8),
    'cpp': ('c++', 0xFFF34B7D),
    'cc': ('c++', 0xFFF34B7D),
    'hpp': ('h++', 0xFFF34B7D),
    'cs': ('c#', 0xFF178600),
    'php': ('php', 0xFF777BB4),
    'rb': ('rb', 0xFFCC342D),
    'swift': ('sw', 0xFFF05138),
    'html': ('<>', 0xFFE34C26),
    'htm': ('<>', 0xFFE34C26),
    'css': ('css', 0xFF563D7C),
    'scss': ('scs', 0xFFC6538C),
    'sass': ('scs', 0xFFC6538C),
    'less': ('les', 0xFF1D365D),
    'vue': ('vue', 0xFF41B883),
    'svelte': ('sv', 0xFFFF3E00),
    'json': ('{}', 0xFFCBCB41),
    'yaml': ('yml', 0xFFCB171E),
    'yml': ('yml', 0xFFCB171E),
    'toml': ('tml', 0xFF9C4221),
    'xml': ('xml', 0xFF0060AC),
    'md': ('md', 0xFF519ABA),
    'sh': ('sh', 0xFF89E051),
    'bash': ('sh', 0xFF89E051),
    'zsh': ('sh', 0xFF89E051),
    'sql': ('sql', 0xFFE38C00),
    'lua': ('lua', 0xFF000080),
    'ex': ('ex', 0xFF6E4A7E),
    'exs': ('ex', 0xFF6E4A7E),
    'hs': ('hs', 0xFF5E5086),
    'scala': ('sc', 0xFFC22D40),
    'r': ('R', 0xFF198CE7),
    'zig': ('zig', 0xFFEC915C),
    'graphql': ('gql', 0xFFE10098),
    'tf': ('tf', 0xFF7B42BC),
    'txt': ('txt', 0xFF8E96A8),
    'lock': ('lck', 0xFF6F737A),
    'png': ('img', 0xFFA074C4),
    'jpg': ('img', 0xFFA074C4),
    'jpeg': ('img', 0xFFA074C4),
    'svg': ('svg', 0xFFFFB13B),
    'webp': ('img', 0xFFA074C4),
  };

  static (String, Color) markFor(String name) {
    final lower = name.toLowerCase();
    final known = _byName[lower];
    if (known != null) return (known.$1, Color(known.$2));
    final dot = lower.lastIndexOf('.');
    final ext = dot < 0 ? '' : lower.substring(dot + 1);
    final e = _byExt[ext];
    if (e != null) return (e.$1, Color(e.$2));
    return ('', Ide.textFaint);
  }

  @override
  Widget build(BuildContext context) {
    if (isDir) {
      return Icon(open ? Icons.folder_open_rounded : Icons.folder_rounded, size: size, color: const Color(0xFF8C99B0));
    }
    final (label, color) = markFor(name);
    if (label.isEmpty) return Icon(Icons.description_outlined, size: size, color: Ide.textFaint);
    // Light badges (yellow JS, JSON) need dark text to stay readable.
    final dark = color.computeLuminance() > 0.45;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.22)),
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.all(1.5),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: Ide.codeFont,
              fontSize: size * 0.5,
              fontWeight: FontWeight.w700,
              height: 1,
              color: dark ? const Color(0xFF1E1F22) : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}
