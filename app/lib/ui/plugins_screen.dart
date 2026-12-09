import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_services.dart';
import '../linuxenv/linux_env.dart';
import '../plugins/activation.dart';
import '../plugins/plugin.dart';
import 'highlight.dart';
import 'linux_env_screen.dart';
import 'theme/ide_theme.dart';
import 'widgets/ide_widgets.dart';
import '../l10n.dart';

/// Install state of a plugin's toolchain in the embedded Linux.
enum ToolState { none, installed, missing, unknown }

ToolState toolState(PluginManifest m, Set<String>? installed) {
  if (m.packages.isEmpty) return ToolState.none;
  if (installed == null) return ToolState.unknown;
  return m.packages.every(installed.contains) ? ToolState.installed : ToolState.missing;
}

/// Extensions store: browse every language, framework and deploy target by
/// development domain, see what each brings, install its toolchain.
class PluginsScreen extends StatefulWidget {
  /// Plugin ids detected in the open project (shown first).
  final List<String> detected;
  const PluginsScreen({super.key, this.detected = const []});

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends State<PluginsScreen> {
  String query = '';
  String? domain; // null = all, 'deploy' = deploy targets
  Set<String>? installed;

  @override
  void initState() {
    super.initState();
    _loadInstalled();
  }

  Future<void> _loadInstalled() async {
    final s = await LinuxEnv.instance.installedPackages(
      provides: AppServices.instance.registry.all.expand((m) => m.packages),
    );
    if (mounted) setState(() => installed = LinuxEnv.instance.isReady ? s : null);
  }

  List<PluginManifest> _filtered() {
    final q = query.trim().toLowerCase();
    final all = AppServices.instance.registry.all.where((m) {
      if (domain == 'deploy') {
        if (m.kind != PluginKind.deploy) return false;
      } else if (domain != null && !m.categories.contains(domain)) {
        return false;
      }
      if (q.isEmpty) return true;
      return m.name.toLowerCase().contains(q) ||
          m.id.contains(q) ||
          m.description.toLowerCase().contains(q) ||
          m.extensions.any((e) => e.toLowerCase() == q.replaceFirst('.', ''));
    }).toList();
    all.sort((a, b) => a.kind != b.kind ? a.kind.index - b.kind.index : a.name.compareTo(b.name));
    return all;
  }

  Future<void> _open(PluginManifest m) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PluginDetailScreen(plugin: m)));
    _loadInstalled();
  }

  @override
  Widget build(BuildContext context) {
    final reg = AppServices.instance.registry;
    final list = _filtered();
    final detected = [
      for (final id in widget.detected)
        if (reg[id] != null) reg[id]!,
    ];
    final langs = list.where((m) => m.kind == PluginKind.language).toList();
    final fws = list.where((m) => m.kind == PluginKind.framework).toList();
    final tools = list.where((m) => m.kind == PluginKind.tool).toList();
    final deps = list.where((m) => m.kind == PluginKind.deploy).toList();
    final usedDomains = {for (final m in reg.all) ...m.categories};

    Widget chip(String? id, String label, IconData icon, Color color) {
      final sel = domain == id;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          avatar: Icon(icon, size: 16, color: sel ? Colors.white : color),
          label: Text(label),
          selected: sel,
          showCheckmark: false,
          selectedColor: Ide.accent,
          backgroundColor: Ide.panel,
          side: BorderSide(color: sel ? Ide.accent : Ide.divider),
          labelStyle: TextStyle(fontSize: 13, color: sel ? Colors.white : Ide.text),
          onSelected: (_) => setState(() => domain = sel ? null : id),
        ),
      );
    }

    Widget section(String title, List<PluginManifest> items) => SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: IdeSection(
            title,
            trailing: Text('${items.length}', style: Ide.label.copyWith(color: Ide.textFaint)),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PluginCard(plugin: items[i], tools: toolState(items[i], installed), onTap: () => _open(items[i])),
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text('Extensions · ${reg.length}'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(112),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  onChanged: (v) => setState(() => query = v),
                  style: const TextStyle(fontSize: 15),
                  decoration: InputDecoration(
                    hintText: tr('Search: react, .py, docker, mobile…', 'Rechercher : react, .py, docker, mobile…'),
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                  ),
                ),
              ),
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                  children: [
                    chip(null, tr('All', 'Tout'), Icons.apps_rounded, Ide.textMuted),
                    for (final d in domains)
                      if (usedDomains.contains(d.id)) chip(d.id, d.label, d.icon, d.color),
                    chip('deploy', tr('Deployment', 'Déploiement'), Icons.rocket_launch_rounded, Ide.info),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: list.isEmpty
          ? EmptyState(
              icon: Icons.extension_off_outlined,
              title: tr('No extensions', 'Aucune extension'),
              message: tr('Try another keyword or category.', 'Essayez un autre mot-clé ou un autre domaine.'),
            )
          : CustomScrollView(
              slivers: [
                if (reg.errors.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: IdeCard(
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded, color: Ide.warning),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tr('${reg.errors.length} invalid manifest(s) skipped', '${reg.errors.length} manifeste(s) invalide(s) ignoré(s)'),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (detected.isNotEmpty && domain == null && query.isEmpty)
                  section(tr('Detected in this project', 'Détectées dans ce projet'), detected),
                if (langs.isNotEmpty) section(tr('Languages', 'Langages'), langs),
                if (fws.isNotEmpty) section('Frameworks', fws),
                if (tools.isNotEmpty) section(tr('Tools, AI agents & quality', 'Outils, agents IA & qualité'), tools),
                if (deps.isNotEmpty) section(tr('Deployment', 'Déploiement'), deps),
                const SliverToBoxAdapter(child: SizedBox(height: 28)),
              ],
            ),
    );
  }
}

/// One extension row in the store / side panel.
class PluginCard extends StatelessWidget {
  final PluginManifest plugin;
  final ToolState tools;
  final VoidCallback onTap;
  final bool compact;
  const PluginCard({super.key, required this.plugin, required this.tools, required this.onTap, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final m = plugin;
    final d = m.categories.map(domainById).whereType<Domain>().firstOrNull;
    return IdeCard(
      onTap: onTap,
      padding: EdgeInsets.all(compact ? 10 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PluginIcon(m, size: compact ? 34 : 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        m.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ToolBadge(tools),
                  ],
                ),
                if (m.description.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    m.description,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Ide.textMuted, height: 1.3),
                  ),
                ],
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (d != null) Pill(d.label, color: d.color, icon: d.icon),
                    if (isOnDemand(m) && PluginActivation.instance.isActive(m.id))
                      Pill(tr('In Run', 'Dans Exécuter'), color: Ide.info, icon: Icons.play_circle_outline_rounded),
                    if (m.lsp != null) const Pill('Intelligence', color: Ide.success, icon: Icons.bolt_rounded),
                    if (m.tasks.isNotEmpty)
                      Pill(tr('${m.tasks.length} task${m.tasks.length > 1 ? 's' : ''}', '${m.tasks.length} tâche${m.tasks.length > 1 ? 's' : ''}'), icon: Icons.play_arrow_rounded),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolBadge extends StatelessWidget {
  final ToolState state;
  const _ToolBadge(this.state);
  @override
  Widget build(BuildContext context) => switch (state) {
    ToolState.installed => Pill(tr('Ready', 'Prêt'), color: Ide.success, icon: Icons.check_rounded, filled: true),
    ToolState.missing => Pill(tr('Tools to install', 'Outils à installer'), color: Ide.warning, filled: true),
    _ => const SizedBox.shrink(),
  };
}

/// Full page for one extension: what it brings, its tasks, its toolchain.
class PluginDetailScreen extends StatefulWidget {
  final PluginManifest plugin;
  const PluginDetailScreen({super.key, required this.plugin});
  @override
  State<PluginDetailScreen> createState() => _PluginDetailScreenState();
}

class _PluginDetailScreenState extends State<PluginDetailScreen> {
  Set<String>? installed;

  PluginManifest get m => widget.plugin;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await LinuxEnv.instance.installedPackages(
      provides: AppServices.instance.registry.all.expand((m) => m.packages),
    );
    if (mounted) setState(() => installed = LinuxEnv.instance.isReady ? s : null);
  }

  Future<void> _needLinux() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinuxEnvScreen()));
    _refresh();
  }

  Future<void> _installTools() async {
    if (!LinuxEnv.instance.isReady) return _needLinux();
    final ok = await showPackageInstall(context, m.packages, title: tr('${m.name} tools', 'Outils ${m.name}'));
    if (ok) _refresh();
  }

  Future<void> _installLsp() async {
    if (!LinuxEnv.instance.isReady) return _needLinux();
    final lsp = m.lsp!;
    final cmd = m.packages.isEmpty ? lsp.install! : 'apk add --no-cache ${m.packages.join(' ')} && ${lsp.install!}';
    final ok = await showLinuxCommand(context, cmd, title: tr('Language server ${lsp.command}', 'Serveur de langage ${lsp.command}'));
    if (ok) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final reg = AppServices.instance.registry;
    final tools = toolState(m, installed);
    final hasHighlight = m.highlight != null && highlightModes.containsKey(m.highlight);
    final linuxReady = LinuxEnv.instance.isReady;

    Widget feature(IconData icon, String title, String detail, bool available) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: available ? Ide.success : Ide.textFaint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 14, color: available ? Ide.text : Ide.textFaint)),
                Text(detail, style: const TextStyle(fontSize: 12.5, color: Ide.textFaint)),
              ],
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(m.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(
            children: [
              PluginIcon(m, size: 64),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Pill(kindLabel(m.kind), color: Ide.accent),
                        for (final c in m.categories)
                          if (domainById(c) case final d?) Pill(d.label, color: d.color, icon: d.icon),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (m.description.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(m.description, style: const TextStyle(fontSize: 14.5, color: Ide.textMuted, height: 1.4)),
          ],
          const SizedBox(height: 18),
          if (m.packages.isNotEmpty)
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: tools == ToolState.installed ? null : _installTools,
              icon: Icon(tools == ToolState.installed ? Icons.check_rounded : Icons.download_rounded),
              label: Text(
                !linuxReady
                    ? tr('Install Linux, then the tools', 'Installer Linux puis les outils')
                    : tools == ToolState.installed
                    ? tr('Tools installed', 'Outils installés')
                    : tr('Install tools', 'Installer les outils'),
              ),
            ),
          if (m.lsp?.install != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                side: const BorderSide(color: Ide.divider),
              ),
              onPressed: _installLsp,
              icon: const Icon(Icons.bolt_rounded),
              label: Text(tr('Install code intelligence (${m.lsp!.command})', 'Installer l\'intelligence de code (${m.lsp!.command})')),
            ),
          ],
          if (isOnDemand(m)) ...[
            const SizedBox(height: 8),
            IdeCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: PluginActivation.instance.isActive(m.id),
                onChanged: (v) async {
                  await PluginActivation.instance.set(m.id, v);
                  if (mounted) setState(() {});
                },
                title: Text(tr('Show in Run', 'Afficher dans Exécuter'), style: TextStyle(fontSize: 14.5)),
                subtitle: Text(
                  m.detect.isEmpty
                      ? tr('Its tasks appear in every project.', 'Ses tâches apparaissent dans tous les projets.')
                      : tr('Always, or only if the project contains ${m.detect.take(2).join(' / ')}.', 'Toujours, ou seulement si le projet contient ${m.detect.take(2).join(' / ')}.'),
                  style: const TextStyle(fontSize: 12.5, color: Ide.textFaint),
                ),
              ),
            ),
          ],
          IdeSection(tr('Features', 'Fonctionnalités'), padding: EdgeInsets.fromLTRB(0, 24, 0, 6)),
          if (m.kind == PluginKind.language) ...[
            feature(
              Icons.palette_outlined,
              tr('Syntax highlighting', 'Coloration syntaxique'),
              hasHighlight ? 'Grammaire ${m.highlight}' : tr('Plain text', 'Texte brut'),
              hasHighlight,
            ),
            feature(
              Icons.bolt_rounded,
              tr('Code intelligence', 'Intelligence de code'),
              m.lsp == null ? tr('No language server', 'Pas de serveur de langage') : tr('Errors, completion, definitions via ${m.lsp!.command}', 'Erreurs, complétion, définitions via ${m.lsp!.command}'),
              m.lsp != null,
            ),
          ],
          if (m.extends_.isNotEmpty)
            feature(
              Icons.account_tree_outlined,
              tr('Depends on', 'S\'appuie sur'),
              m.extends_.map((e) => reg[e]?.name ?? e).join(', '),
              true,
            ),
          if (m.detect.isNotEmpty)
            feature(
              Icons.travel_explore_rounded,
              tr('Auto-detection', 'Détection automatique'),
              '${m.detect.join(', ')}${m.detectContains == null ? '' : ' (contient ${m.detectContains})'}',
              true,
            ),
          if (m.prepare.isNotEmpty)
            feature(
              Icons.auto_fix_high_rounded,
              tr('Auto-setup', 'Préparation automatique'),
              m.prepare.map((p) => p.label).join(' · '),
              true,
            ),
          feature(
            Icons.play_circle_outline_rounded,
            tr('Run & tasks', 'Exécution & tâches'),
            m.tasks.isEmpty ? tr('No tasks', 'Aucune tâche') : tr('${m.tasks.length} task(s) in Run', '${m.tasks.length} tâche(s) dans Run'),
            m.tasks.isNotEmpty,
          ),
          if (m.tasks.isNotEmpty) ...[
            IdeSection(tr('Tasks', 'Tâches'), padding: EdgeInsets.fromLTRB(0, 20, 0, 6)),
            for (final t in m.tasks)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Ide.panel, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    Icon(
                      t.background ? Icons.all_inclusive_rounded : Icons.play_arrow_rounded,
                      size: 18,
                      color: Ide.success,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.label, style: const TextStyle(fontSize: 13.5)),
                          const SizedBox(height: 2),
                          Text(t.command, style: Ide.code(size: 11.5, color: Ide.textFaint)),
                        ],
                      ),
                    ),
                    if (t.target == RunTarget.remote)
                      Tooltip(
                        message: tr('Runs on the remote host', 'S\'exécute sur l\'hôte distant'),
                        child: Icon(Icons.cloud_outlined, size: 16, color: Ide.textFaint),
                      ),
                  ],
                ),
              ),
          ],
          if (m.extensions.isNotEmpty || m.filenames.isNotEmpty) ...[
            IdeSection(tr('Supported files', 'Fichiers pris en charge'), padding: EdgeInsets.fromLTRB(0, 20, 0, 8)),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final e in m.extensions) Pill('.$e'), for (final f in m.filenames) Pill(f)],
            ),
          ],
          if (m.packages.isNotEmpty) ...[
            const IdeSection('Paquets Linux', padding: EdgeInsets.fromLTRB(0, 20, 0, 8)),
            InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: 'apk add ${m.packages.join(' ')}'));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Command copied', 'Commande copiée'))));
              },
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Ide.editor, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    Expanded(child: Text('apk add ${m.packages.join(' ')}', style: Ide.code(size: 12))),
                    const Icon(Icons.copy_rounded, size: 16, color: Ide.textFaint),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
