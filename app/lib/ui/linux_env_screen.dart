import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../linuxenv/linux_env.dart';
import 'theme/ide_theme.dart';
import 'widgets/file_icon.dart';

/// Self-check shown in the Linux screen: network, disk, tools, Node fixes.
const _diagnosticScript = r'''
ok() { echo "  ✓ $1"; }; ko() { echo "  ✗ $1"; }
echo "Réseau"
wget -q -T 10 -O /dev/null https://dl-cdn.alpinelinux.org/alpine/ && ok "dépôt Alpine joignable" || ko "dépôt Alpine injoignable (Wi-Fi, VPN, DNS ?)"
wget -q -T 10 -O /dev/null https://registry.npmjs.org/ && ok "registre npm joignable" || ko "registre npm injoignable"
wget -q -T 10 -O /dev/null https://pypi.org/simple/ && ok "PyPI joignable" || ko "PyPI injoignable"
echo "Disque"
echo test > /tmp/.mobcode-w && rm /tmp/.mobcode-w && ok "écriture" || ko "écriture impossible"
df -h / | awk 'NR==2 {print "  · libre : " $4}'
echo "Outils"
for c in node npm python3 pip3 git gcc clang cmake java go cargo; do
  if command -v $c >/dev/null 2>&1; then
    if [ $c = go ]; then v=$(go version); else v=$($c --version 2>&1 | head -1); fi; ok "$c — $v"
  else echo "  · $c non installé"; fi
done
echo "Correctifs Android"
[ -f /etc/mobcode/node-android.cjs ] && ok "Node : interfaces réseau & CPU (config v$(cat /etc/mobcode/version))" || ko "absents : redémarrez MobCode"
command -v node >/dev/null && node -e "console.log('  · CPU vus par Node :', require('os').cpus().length)"
echo "Terminé."
''';

/// Toolchain bundles offered in one tap (Alpine package names).
class ToolBundle {
  final String name;
  final String iconFile;
  final List<String> packages;
  final String probe; // command proving it is installed
  const ToolBundle(this.name, this.iconFile, this.packages, this.probe);
}

const toolBundles = <ToolBundle>[
  ToolBundle('Python 3', 'a.py', ['python3', 'py3-pip'], 'python3 --version'),
  ToolBundle('Node.js', 'a.js', ['nodejs', 'npm'], 'node --version'),
  ToolBundle('Git', '.gitignore', ['git', 'openssh-client'], 'git --version'),
  ToolBundle('C / C++', 'a.cpp', ['build-base', 'clang', 'clang-extra-tools', 'cmake'], 'cc --version'),
  ToolBundle('Go', 'a.go', ['go'], 'go version'),
  ToolBundle('Rust', 'a.rs', ['rust', 'cargo'], 'cargo --version'),
  ToolBundle('Java', 'a.java', ['openjdk21'], 'java -version'),
  ToolBundle('PHP', 'a.php', ['php83', 'composer'], 'php --version'),
];

class LinuxEnvScreen extends StatefulWidget {
  const LinuxEnvScreen({super.key});
  @override
  State<LinuxEnvScreen> createState() => _LinuxEnvScreenState();
}

class _LinuxEnvScreenState extends State<LinuxEnvScreen> {
  final env = LinuxEnv.instance;
  final _installed = <String, bool>{};
  int? _diskBytes;

  @override
  void initState() {
    super.initState();
    env.addListener(_changed);
    _refreshFacts();
  }

  @override
  void dispose() {
    env.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (env.isReady && _installed.isEmpty) _refreshFacts();
  }

  Future<void> _refreshFacts() async {
    if (!env.isReady) return;
    for (final b in toolBundles) {
      final missing = await env.missingPackages(b.packages);
      if (!mounted) return;
      setState(() => _installed[b.name] = missing.isEmpty);
    }
    final bytes = await env.diskUsageBytes();
    if (mounted) setState(() => _diskBytes = bytes);
  }

  Future<void> _installBundle(ToolBundle b) async {
    final ok = await showPackageInstall(context, b.packages, title: 'Installer ${b.name}');
    if (ok) _refreshFacts();
  }

  Future<void> _uninstall() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer l\'environnement Linux ?'),
        content: const Text(
          'Tous les outils installés (Python, Node, paquets…) et les fichiers de /root seront supprimés. '
          'Vos projets ne sont pas touchés.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Ide.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await env.uninstall();
      _installed.clear();
      _diskBytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Environnement Linux')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _StatusCard(env: env, diskBytes: _diskBytes),
          const SizedBox(height: 16),
          if (env.state == LinuxEnvState.notInstalled || env.state == LinuxEnvState.failed)
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: env.install,
              icon: const Icon(Icons.download_rounded),
              label: Text(env.state == LinuxEnvState.failed ? 'Réessayer l\'installation' : 'Installer Linux (3,8 Mo)'),
            ),
          if (env.isReady) ...[
            const Text('OUTILS', style: Ide.label),
            const SizedBox(height: 8),
            for (final b in toolBundles)
              Card(
                color: Ide.panel,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(color: Ide.divider),
                ),
                child: ListTile(
                  leading: FileIcon(b.iconFile, size: 24),
                  title: Text(b.name, style: const TextStyle(fontSize: 14.5)),
                  subtitle: Text(b.packages.join(' · '), style: Ide.code(size: 11, color: Ide.textFaint)),
                  trailing: switch (_installed[b.name]) {
                    true => const Icon(Icons.check_circle_rounded, color: Ide.success),
                    false => FilledButton.tonal(onPressed: () => _installBundle(b), child: const Text('Installer')),
                    null => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  },
                ),
              ),
            const SizedBox(height: 16),
            const Text(
              'Tout autre paquet Alpine s\'installe depuis le terminal :  apk add <paquet>\n'
              'Les tâches « Run » proposent d\'installer automatiquement ce qui leur manque.',
              style: TextStyle(fontSize: 12.5, color: Ide.textFaint),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                side: const BorderSide(color: Ide.divider),
              ),
              onPressed: () => showLinuxCommand(context, _diagnosticScript, title: 'Diagnostic de l\'environnement'),
              icon: const Icon(Icons.health_and_safety_outlined),
              label: const Text('Diagnostiquer'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Ide.error,
                side: const BorderSide(color: Ide.divider),
              ),
              onPressed: _uninstall,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Supprimer l\'environnement'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final LinuxEnv env;
  final int? diskBytes;
  const _StatusCard({required this.env, required this.diskBytes});

  @override
  Widget build(BuildContext context) {
    final (icon, color, title, detail) = switch (env.state) {
      LinuxEnvState.ready => (
        Icons.check_circle_rounded,
        Ide.success,
        'Alpine Linux ${LinuxEnv.alpineVersion} installé',
        diskBytes == null ? 'Prêt' : 'Prêt · ${(diskBytes! / 1024 / 1024).toStringAsFixed(0)} Mo utilisés',
      ),
      LinuxEnvState.installing => (Icons.downloading_rounded, Ide.accent, 'Installation en cours', env.step),
      LinuxEnvState.failed => (Icons.error_outline_rounded, Ide.error, 'Échec de l\'installation', env.error ?? ''),
      LinuxEnvState.unsupported => (Icons.block_rounded, Ide.textFaint, 'Non disponible', env.error ?? ''),
      LinuxEnvState.notInstalled => (
        Icons.terminal_rounded,
        Ide.accent,
        'Linux n\'est pas encore installé',
        'Exécutez Python, Node.js, git, gcc, Go, Rust… directement sur le téléphone, sans root. '
            'Alpine Linux (3,8 Mo) est téléchargé une fois puis vérifié (SHA-256).',
      ),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ide.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Ide.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(detail, style: const TextStyle(color: Ide.textMuted, fontSize: 13)),
          if (env.state == LinuxEnvState.installing) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: env.progress, minHeight: 6),
            ),
          ],
        ],
      ),
    );
  }
}

/// Runs `apk add` for [packages] and streams its output. Returns success.
Future<bool> showPackageInstall(BuildContext context, List<String> packages, {String? title}) => showLinuxCommand(
  context,
  'apk add --no-cache ${packages.join(' ')}',
  title: title ?? 'Installation',
  subtitle: packages.join(' '),
);

/// Runs [command] inside the embedded Linux with a live log. Returns success.
Future<bool> showLinuxCommand(BuildContext context, String command, {required String title, String? subtitle}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    isScrollControlled: true,
    builder: (_) => _PackageInstallSheet(command: command, title: title, subtitle: subtitle ?? command),
  );
  return r ?? false;
}

class _PackageInstallSheet extends StatefulWidget {
  final String command;
  final String title;
  final String subtitle;
  const _PackageInstallSheet({required this.command, required this.title, required this.subtitle});
  @override
  State<_PackageInstallSheet> createState() => _PackageInstallSheetState();
}

class _PackageInstallSheetState extends State<_PackageInstallSheet> {
  final _log = <String>[];
  final _scroll = ScrollController();
  int? exitCode;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final w = LinuxEnv.instance.wrap(widget.command, cwd: '/root');
    try {
      final proc = await Process.start(
        w.executable,
        w.arguments,
        environment: w.environment,
        includeParentEnvironment: false,
      );
      void add(String line) {
        if (!mounted) return;
        setState(() => _log.add(line));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
      }

      final out = proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(add);
      final err = proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(add);
      final code = await proc.exitCode;
      await out.asFuture<void>();
      await err.asFuture<void>();
      if (mounted) setState(() => exitCode = code);
    } catch (e) {
      if (mounted) {
        setState(() {
          _log.add('$e');
          exitCode = -1;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = exitCode != null;
    final ok = exitCode == 0;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            ListTile(
              leading: done
                  ? Icon(
                      ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                      color: ok ? Ide.success : Ide.error,
                    )
                  : const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
              title: Text(widget.title),
              subtitle: Text(
                widget.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Ide.code(size: 11.5, color: Ide.textFaint),
              ),
            ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Ide.editor, borderRadius: BorderRadius.circular(8)),
                child: ListView.builder(
                  controller: _scroll,
                  itemCount: _log.length,
                  itemBuilder: (_, i) => Text(_log[i], style: Ide.code(size: 11.5, color: Ide.textMuted)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: done ? () => Navigator.pop(context, ok) : null,
                child: Text(done ? (ok ? 'Terminé' : 'Fermer') : 'Installation…'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
