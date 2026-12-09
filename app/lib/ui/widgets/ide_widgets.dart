import 'package:flutter/material.dart';

import '../../plugins/plugin.dart';
import '../theme/ide_theme.dart';
import 'file_icon.dart';
import '../../l10n.dart';

/// Shared building blocks so every screen speaks the same visual language.

/// Upper-case section label with optional trailing widget.
class IdeSection extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final EdgeInsets padding;
  const IdeSection(this.title, {super.key, this.trailing, this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 8)});

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Expanded(child: Text(title.toUpperCase(), style: Ide.label)),
        ?trailing,
      ],
    ),
  );
}

/// Bordered surface card, tappable.
class IdeCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final bool highlighted;
  const IdeCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
    this.margin = EdgeInsets.zero,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Material(
      color: highlighted ? Ide.accentSoft : Ide.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: highlighted ? Ide.accent : Ide.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

/// Small rounded label (status, kind, capability).
class Pill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  final bool filled;
  const Pill(this.label, {super.key, this.color = Ide.textMuted, this.icon, this.filled = false});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: filled ? color.withValues(alpha: 0.18) : null,
      border: Border.all(color: color.withValues(alpha: filled ? 0 : 0.55)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 11, color: color), const SizedBox(width: 3)],
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w500),
        ),
      ],
    ),
  );
}

/// Centered empty / unavailable state.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: Ide.panel, borderRadius: BorderRadius.circular(16)),
            child: Icon(icon, size: 28, color: Ide.textFaint),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          if (message != null) ...[
            const SizedBox(height: 6),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Ide.textMuted),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// Development domain of a plugin.
class Domain {
  final String id;
  final String en;
  final String fr;
  String get label => tr(en, fr);
  final IconData icon;
  final Color color;
  const Domain(this.id, this.en, this.fr, this.icon, this.color);
}

List<Domain> get domains => const <Domain>[
  Domain('web', 'Web', 'Web', Icons.language_rounded, Color(0xFF3592C4)),
  Domain('mobile', 'Mobile', 'Mobile', Icons.phone_iphone_rounded, Color(0xFF5FB865)),
  Domain('backend', 'Backend & API', 'Backend & API', Icons.dns_rounded, Color(0xFFC77DBB)),
  Domain('ai', 'AI & agents', 'IA & agents', Icons.auto_awesome_rounded, Color(0xFFD97757)),
  Domain('desktop', 'Desktop', 'Desktop', Icons.desktop_windows_rounded, Color(0xFF6FAFBD)),
  Domain('data', 'Data & AI', 'Data & IA', Icons.insights_rounded, Color(0xFFF2C55C)),
  Domain('devops', 'DevOps & Cloud', 'DevOps & Cloud', Icons.cloud_sync_rounded, Color(0xFF2AACB8)),
  Domain('game', 'Games', 'Jeux', Icons.sports_esports_rounded, Color(0xFFF75464)),
  Domain('embedded', 'Embedded & IoT', 'Embarqué & IoT', Icons.developer_board_rounded, Color(0xFF00979D)),
  Domain('systems', 'Systems', 'Systèmes', Icons.memory_rounded, Color(0xFFDEA584)),
  Domain('security', 'Security & reverse', 'Sécurité & reverse', Icons.security_rounded, Color(0xFFE5534B)),
  Domain('database', 'Databases', 'Bases de données', Icons.storage_rounded, Color(0xFFE38C00)),
  Domain('docs', 'Documentation', 'Documentation', Icons.menu_book_rounded, Color(0xFF8C99B0)),
  Domain('blockchain', 'Blockchain', 'Blockchain', Icons.link_rounded, Color(0xFF9E7CFF)),
  Domain('scripting', 'Scripts', 'Scripts', Icons.code_rounded, Color(0xFF89E051)),
  Domain('tooling', 'Build & quality', 'Build & qualité', Icons.construction_rounded, Color(0xFFCF8E6D)),
  Domain('general', 'Languages', 'Langages', Icons.translate_rounded, Color(0xFF9DA0A8)),
];

Domain? domainById(String id) {
  for (final d in domains) {
    if (d.id == id) return d;
  }
  return null;
}

/// Brand-like marks for frameworks / deploy targets (label, color).
const _brandMarks = <String, (String, int)>{
  'flutter': ('Fl', 0xFF02569B),
  'react': ('Re', 0xFF61DAFB),
  'react-native': ('RN', 0xFF61DAFB),
  'nextjs': ('N', 0xFFE4E4E4),
  'vue': ('Vue', 0xFF41B883),
  'nuxt': ('Nx', 0xFF00DC82),
  'angular': ('Ng', 0xFFDD0031),
  'svelte': ('Sv', 0xFFFF3E00),
  'astro': ('As', 0xFFFF5D01),
  'tailwind': ('Tw', 0xFF38BDF8),
  'express': ('Ex', 0xFF8E96A8),
  'express-ts': ('Hn', 0xFFE36002),
  'nestjs': ('Ne', 0xFFE0234E),
  'django': ('Dj', 0xFF0C4B33),
  'flask': ('Fk', 0xFFBCBEC4),
  'fastapi': ('FA', 0xFF009688),
  'spring-boot': ('Sp', 0xFF6DB33F),
  'laravel': ('Lv', 0xFFFF2D20),
  'symfony': ('Sf', 0xFFBCBEC4),
  'rails': ('Rl', 0xFFCC0000),
  'dotnet': ('.N', 0xFF512BD4),
  'android-gradle': ('An', 0xFF3DDC84),
  'capacitor': ('Cp', 0xFF119EFF),
  'kmp': ('KM', 0xFFA97BFF),
  'ios-swift': ('iOS', 0xFFF05138),
  'electron': ('El', 0xFF47848F),
  'tauri': ('Ta', 0xFFFFC131),
  'gin': ('Gn', 0xFF00ADD8),
  'axum': ('Ax', 0xFFDEA584),
  'phoenix': ('Ph', 0xFFFD4F00),
  'ktor': ('Kt', 0xFFA97BFF),
  'jupyter': ('Ju', 0xFFF37626),
  'streamlit': ('St', 0xFFFF4B4B),
  'ml-python': ('ML', 0xFFEE4C2C),
  'ansible': ('An', 0xFFEE0000),
  'helm': ('Hm', 0xFF0F1689),
  'gh-actions': ('GA', 0xFF2088FF),
  'platformio': ('Pio', 0xFFF5822A),
  'godot': ('Gd', 0xFF478CBF),
  'love2d': ('Lö', 0xFFE74A99),
  'prisma-orm': ('Pr', 0xFF5A67D8),
  'mkdocs': ('Mk', 0xFF526CFE),
  'docusaurus': ('Do', 0xFF3ECC5F),
  'hardhat': ('Hh', 0xFFFFF100),
  'foundry': ('Fo', 0xFFBCBEC4),
  'cargo-workspace': ('Ca', 0xFFDEA584),
  'docker-compose': ('Dc', 0xFF2496ED),
  'git': ('git', 0xFFF05032),
  'ssh-rsync': ('ssh', 0xFF8E96A8),
  'docker': ('dkr', 0xFF2496ED),
  'github-actions': ('GA', 0xFF2088FF),
  'vercel': ('▲', 0xFFE4E4E4),
  'netlify': ('Nf', 0xFF00C7B7),
  'firebase': ('Fb', 0xFFFFCA28),
  'cloudflare': ('CF', 0xFFF38020),
  'fly': ('Fly', 0xFF8B5CF6),
  'render': ('Rd', 0xFF46E3B7),
  'kubernetes': ('k8s', 0xFF326CE5),
  'google-play': ('GP', 0xFF01875F),
  'claude-code': ('✳', 0xFFD97757),
  'codex-cli': ('Cx', 0xFF10A37F),
  'gemini-cli': ('✦', 0xFF4285F4),
  'opencode': ('oc', 0xFFBCBEC4),
  'aider': ('Ai', 0xFF14B014),
  'ollama': ('Ol', 0xFFE4E4E4),
  'llm-cli': ('llm', 0xFF8E96A8),
  'anthropic-sdk': ('Cl', 0xFFD97757),
  'anthropic-sdk-ts': ('Cl', 0xFFD97757),
  'langchain': ('LC', 0xFF1C3C3C),
  'mcp-server': ('MCP', 0xFFBCBEC4),
  'mcp-server-py': ('MCP', 0xFF3572A5),
  'binary-analysis': ('ELF', 0xFF6E7681),
  'radare2': ('r2', 0xFFE5534B),
  'apk-reverse': ('APK', 0xFF3DDC84),
  'gdb-gef': ('gef', 0xFFA23B72),
  'yara': ('Ya', 0xFFCB2431),
  'upx': ('upx', 0xFF8E96A8),
  'nmap': ('nm', 0xFF4682B4),
  'avr': ('AVR', 0xFF00979D),
  'arm-cortex': ('ARM', 0xFF0091BD),
  'arduino-cli': ('∞', 0xFF00979D),
  'esp32': ('ESP', 0xFFE7352C),
  'micropython': ('µPy', 0xFF2B2728),
  'zephyr': ('Zr', 0xFF7929D2),
  'adb': ('adb', 0xFF3DDC84),
  'expo': ('Ex', 0xFFE4E4E4),
  'sphinx': ('Sx', 0xFF0A507A),
  'mdbook': ('mdB', 0xFFF4A261),
  'doxygen': ('Dx', 0xFF2C4AA8),
  'pandoc': ('Pd', 0xFF8E96A8),
  'typst': ('Ty', 0xFF239DAD),
  'vitepress': ('Vp', 0xFF646CFF),
  'typedoc': ('TD', 0xFF3178C6),
  'hugo': ('Hu', 0xFFFF4088),
  'zola': ('Zo', 0xFFBCBEC4),
  'phaser': ('Ph', 0xFF8E44AD),
  'threejs': ('3js', 0xFFE4E4E4),
  'pixijs': ('Px', 0xFFE91E63),
  'pygame': ('Pg', 0xFF6CC644),
  'raylib': ('ray', 0xFFE4E4E4),
  'bevy': ('Bv', 0xFF8E96A8),
  'eas': ('EAS', 0xFF4630EB),
  'github-pages': ('GP', 0xFF8E96A8),
  'github-release': ('Rel', 0xFF8E96A8),
  'aws': ('aws', 0xFFFF9900),
  'opentofu': ('Tf', 0xFFFFDA18),
  'supabase': ('Sb', 0xFF3ECF8E),
  'railway': ('Rw', 0xFFBCBEC4),
  'heroku': ('He', 0xFF7056BF),
  'deno-deploy': ('De', 0xFFE4E4E4),
  'npm-publish': ('npm', 0xFFCB3837),
  'pypi': ('PyPI', 0xFF3775A9),
  'crates-io': ('Cr', 0xFFDEA584),
  'app-store': ('AS', 0xFF0D96F6),
};

/// Consistent icon for any plugin: file mark for languages, brand mark for
/// frameworks / deploy targets.
class PluginIcon extends StatelessWidget {
  final PluginManifest plugin;
  final double size;
  const PluginIcon(this.plugin, {super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final brand = _brandMarks[plugin.id];
    Widget inner;
    if (plugin.kind == PluginKind.language && brand == null) {
      final sample = plugin.extensions.isNotEmpty
          ? 'f.${plugin.extensions.first}'
          : (plugin.filenames.isNotEmpty ? plugin.filenames.first : plugin.id);
      inner = FileIcon(sample, size: size * 0.6);
    } else if (brand != null) {
      final color = Color(brand.$2);
      final dark = color.computeLuminance() > 0.45;
      inner = Container(
        width: size * 0.62,
        height: size * 0.62,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.16)),
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Text(
              brand.$1,
              style: Ide.code(
                size: size * 0.28,
                color: dark ? const Color(0xFF1E1F22) : Colors.white,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
    } else {
      inner = Icon(
        switch (plugin.kind) {
          PluginKind.deploy => Icons.rocket_launch_rounded,
          PluginKind.tool => Icons.construction_rounded,
          _ => Icons.layers_rounded,
        },
        size: size * 0.5,
        color: switch (plugin.kind) {
          PluginKind.deploy => Ide.info,
          PluginKind.tool => const Color(0xFFCF8E6D),
          _ => Ide.accent,
        },
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Ide.editor,
        borderRadius: BorderRadius.circular(size * 0.26),
        border: Border.all(color: Ide.divider),
      ),
      child: inner,
    );
  }
}

String kindLabel(PluginKind k) => switch (k) {
  PluginKind.language => tr('Language', 'Langage'),
  PluginKind.framework => 'Framework',
  PluginKind.tool => tr('Tool', 'Outil'),
  PluginKind.deploy => tr('Deployment', 'Déploiement'),
};
