import 'package:flutter/material.dart';

import '../app_services.dart';
import '../app_version.dart';
import '../linuxenv/linux_env.dart';
import '../run/ssh_profiles.dart';
import '../workspace/project_fs.dart';
import '../workspace/projects.dart';
import 'editor_screen.dart';
import 'linux_env_screen.dart';
import 'new_project_screen.dart';
import 'plugins_screen.dart';
import 'settings_screen.dart';
import 'ssh_profiles_screen.dart';
import 'theme/ide_theme.dart';
import 'widgets/file_icon.dart';
import '../l10n.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Project>? projects;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await AppServices.instance.projects.list();
    if (mounted) setState(() => projects = p);
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _open(Project p, {String? file}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorScreen(project: p, initialFile: file),
      ),
    );
    _load();
  }

  Future<void> _newProject() async {
    final created = await Navigator.of(
      context,
    ).push<(Project, String?)>(MaterialPageRoute(builder: (_) => const NewProjectScreen()));
    if (created != null) await _open(created.$1, file: created.$2);
    _load();
  }

  Future<List<SshProfile>?> _profilesOrCreate() async {
    var profiles = await AppServices.instance.ssh.list();
    if (!mounted) return null;
    if (profiles.isEmpty) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SshProfileEditor()));
      profiles = await AppServices.instance.ssh.list();
      if (profiles.isEmpty || !mounted) return null;
    }
    return profiles;
  }

  Future<void> _openRemote() async {
    final profiles = await _profilesOrCreate();
    if (profiles == null || !mounted) return;
    final result = await showDialog<(SshProfile, String)>(
      context: context,
      builder: (_) =>
          _RemoteDialog(profiles: profiles, title: tr('Open a remote folder', 'Ouvrir un dossier distant'), fieldLabel: tr('Folder (e.g. ~/api)', 'Dossier (ex. ~/api)')),
    );
    if (result == null) return;
    final (profile, raw) = result;
    final path = _normalizeRemote(raw);
    final name = path.split('/').where((s) => s.isNotEmpty && s != '.').lastOrNull ?? profile.host;
    final p = await AppServices.instance.projects.addRemote(name, profile.id, path);
    await _open(p);
  }

  /// SFTP paths are relative to the login directory: "~/x" → "x".
  static String _normalizeRemote(String v) {
    v = v.trim();
    if (v.startsWith('~/')) v = v.substring(2);
    if (v == '~' || v.isEmpty) v = '.';
    return v;
  }

  Future<void> _clone() async {
    final profiles = await _profilesOrCreate();
    if (profiles == null || !mounted) return;
    final result = await showDialog<(SshProfile, String)>(
      context: context,
      builder: (_) => _RemoteDialog(
        profiles: profiles,
        title: tr('Clone a git repository', 'Cloner un dépôt git'),
        fieldLabel: tr('URL (https://… or git@…)', 'URL (https://… ou git@…)'),
        hint: tr('The repository is cloned on the host, in your home folder.', 'Le dépôt est cloné sur l\'hôte, dans votre dossier personnel.'),
      ),
    );
    if (result == null || !mounted) return;
    final (profile, url) = result;
    final repo = url.trim().split('/').last.replaceAll(RegExp(r'\.git$'), '');
    if (repo.isEmpty || ProjectStore.validateName(repo) != null) return _snack(tr('Invalid repository URL', 'URL de dépôt invalide'));
    final progress = _progress(tr('Cloning $repo…', 'Clonage de $repo…'));
    try {
      final client = await AppServices.instance.ssh.connect(profile);
      final home = await SftpFs.open(client, '.');
      final q = "'${url.trim().replaceAll("'", r"'\''")}'";
      final r = await home.exec('GIT_TERMINAL_PROMPT=0 git clone --depth 50 $q $repo 2>&1');
      await home.close();
      progress.close();
      if (!r.ok) return _snack(r.code == 127 ? tr('git is not installed on the host', 'git n\'est pas installé sur l\'hôte') : r.out.trim().split('\n').last);
      final p = await AppServices.instance.projects.addRemote(repo, profile.id, repo);
      await _open(p);
    } catch (e) {
      progress.close();
      _snack('$e');
    }
  }

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> _progress(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(minutes: 5),
          content: Row(
            children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 14),
              Text(text),
            ],
          ),
        ),
      );

  Future<void> _projectMenu(Project p) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: _ProjectIcon(p), title: Text(p.name), subtitle: Text(_location(p))),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: Text(tr('Open', 'Ouvrir')),
              onTap: () => Navigator.pop(ctx, 'open'),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_remove),
              title: Text(tr('Remove from list', 'Retirer de la liste')),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
            if (!p.isRemote)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Ide.error),
                title: Text(tr('Delete project and its files', 'Supprimer le projet et ses fichiers'), style: TextStyle(color: Ide.error)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
          ],
        ),
      ),
    );
    switch (action) {
      case 'open':
        await _open(p);
      case 'remove':
        await AppServices.instance.projects.remove(p);
        _load();
      case 'delete':
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Delete “${p.name}”?', 'Supprimer « ${p.name} » ?')),
            content: Text(tr('All project files will be deleted from the phone. This cannot be undone.', 'Tous les fichiers du projet seront supprimés du téléphone. Action définitive.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'Annuler'))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Ide.error),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Delete', 'Supprimer')),
              ),
            ],
          ),
        );
        if (ok == true) {
          await AppServices.instance.projects.remove(p, deleteFiles: true);
          _load();
        }
    }
  }

  static String _location(Project p) => p.isRemote ? 'SSH · ${p.remotePath}' : tr('Phone', 'Téléphone');

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return tr('just now', 'à l\'instant');
    if (d.inHours < 1) return tr('${d.inMinutes} min ago', 'il y a ${d.inMinutes} min');
    if (d.inDays < 1) return tr('${d.inHours} h ago', 'il y a ${d.inHours} h');
    if (d.inDays < 30) return tr('${d.inDays} d ago', 'il y a ${d.inDays} j');
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final list = projects;
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 8, 8),
                  child: Row(
                    children: [
                      const _Logo(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'MobCode',
                              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                            ),
                            Text(
                              tr('Code and deploy from your phone · v$appVersion', 'Développer et déployer depuis votre téléphone · v$appVersion'),
                              style: TextStyle(fontSize: 12.5, color: Ide.textFaint),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: tr('SSH hosts', 'Hôtes SSH'),
                        onPressed: () =>
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SshProfilesScreen())),
                        icon: const Icon(Icons.dns_outlined),
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded),
                        onSelected: (v) => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => switch (v) {
                              'ext' => const PluginsScreen(),
                              'linux' => const LinuxEnvScreen(),
                              _ => const SettingsScreen(),
                            },
                          ),
                        ),
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'linux', child: Text(tr('Linux environment', 'Environnement Linux'))),
                          PopupMenuItem(value: 'ext', child: Text('Extensions')),
                          PopupMenuItem(value: 'settings', child: Text(tr('Settings', 'Paramètres'))),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListenableBuilder(
                  listenable: LinuxEnv.instance,
                  builder: (context, _) {
                    final env = LinuxEnv.instance;
                    if (env.isReady || env.state == LinuxEnvState.unsupported) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: _ActionCard(
                        icon: env.state == LinuxEnvState.installing
                            ? Icons.downloading_rounded
                            : Icons.terminal_rounded,
                        color: Ide.success,
                        title: env.state == LinuxEnvState.installing ? tr('Installing Linux…', 'Installation de Linux…') : tr('Install Linux', 'Installer Linux'),
                        subtitle: env.state == LinuxEnvState.installing
                            ? env.step
                            : tr('Python, Node, git, gcc… on the phone (Alpine, 3.8 MB)', 'Python, Node, git, gcc… sur le téléphone (Alpine, 3,8 Mo)'),
                        onTap: () =>
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinuxEnvScreen())),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(child: _SectionTitle(tr('Get started', 'Démarrer'))),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final cols = box.maxWidth > 600 ? 3 : 1;
                      final cards = [
                        _ActionCard(
                          icon: Icons.add_rounded,
                          color: Ide.accent,
                          title: tr('New project', 'Nouveau projet'),
                          subtitle: 'Python, Node, React, Flutter, Go, Rust…',
                          onTap: _newProject,
                        ),
                        _ActionCard(
                          icon: Icons.cloud_outlined,
                          color: const Color(0xFF2AACB8),
                          title: tr('Open a remote folder', 'Ouvrir un dossier distant'),
                          subtitle: tr('Edit a repository on a server over SSH', 'Éditer un dépôt sur un serveur via SSH'),
                          onTap: _openRemote,
                        ),
                        _ActionCard(
                          icon: Icons.call_split_rounded,
                          color: const Color(0xFFF05032),
                          title: tr('Clone a git repository', 'Cloner un dépôt git'),
                          subtitle: tr('GitHub, GitLab… on your SSH host', 'GitHub, GitLab… sur votre hôte SSH'),
                          onTap: _clone,
                        ),
                      ];
                      if (cols == 1) {
                        return Column(
                          children: [
                            for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 8), child: c),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          for (final c in cards)
                            Expanded(
                              child: Padding(padding: const EdgeInsets.all(4), child: c),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _SectionTitle(tr('Recent', 'Récents'), trailing: list == null ? null : '${list.length}')),
              if (list == null)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                )
              else if (list.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: Text(
                      tr('No projects yet. Create one from a template to get started.', 'Aucun projet pour l\'instant. Créez-en un à partir d\'un modèle pour commencer.'),
                      style: TextStyle(color: Ide.textFaint, fontSize: 13),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final p = list[i];
                    return InkWell(
                      onTap: () => _open(p),
                      onLongPress: () => _projectMenu(p),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        child: Row(
                          children: [
                            _ProjectIcon(p),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Icon(
                                        p.isRemote ? Icons.cloud_outlined : Icons.phone_android_rounded,
                                        size: 12,
                                        color: Ide.textFaint,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          _location(p),
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12, color: Ide.textFaint),
                                        ),
                                      ),
                                      if (p.hasRemote && !p.isRemote) ...[
                                        const SizedBox(width: 6),
                                        const Icon(Icons.cloud_sync_outlined, size: 12, color: Ide.textFaint),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Text(_ago(p.lastOpened), style: const TextStyle(fontSize: 11.5, color: Ide.textFaint)),
                            IconButton(
                              tooltip: 'Options',
                              onPressed: () => _projectMenu(p),
                              icon: const Icon(Icons.more_horiz_rounded, color: Ide.textFaint, size: 20),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();
  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFF3574F0), Color(0xFF8A5CF5)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(12),
    ),
    alignment: Alignment.center,
    child: Text(
      '</>',
      style: Ide.code(size: 15, color: Colors.white, weight: FontWeight.w700),
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String? trailing;
  const _SectionTitle(this.title, {this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
    child: Row(
      children: [
        Text(title.toUpperCase(), style: Ide.label),
        if (trailing != null) ...[
          const SizedBox(width: 6),
          Text(trailing!, style: Ide.label.copyWith(color: Ide.textFaint)),
        ],
      ],
    ),
  );
}

class _ActionCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _ActionCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Ide.panel,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: Ide.divider),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: const TextStyle(fontSize: 12.5, color: Ide.textFaint)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Ide.textFaint),
          ],
        ),
      ),
    ),
  );
}

class _ProjectIcon extends StatelessWidget {
  final Project p;
  const _ProjectIcon(this.p);
  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: Ide.panel,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Ide.divider),
    ),
    alignment: Alignment.center,
    child: p.iconFile != null
        ? FileIcon(p.iconFile!, size: 22)
        : Icon(p.isRemote ? Icons.cloud_outlined : Icons.folder_rounded, color: const Color(0xFF8C99B0), size: 22),
  );
}

class _RemoteDialog extends StatefulWidget {
  final List<SshProfile> profiles;
  final String title;
  final String fieldLabel;
  final String? hint;
  const _RemoteDialog({required this.profiles, required this.title, required this.fieldLabel, this.hint});
  @override
  State<_RemoteDialog> createState() => _RemoteDialogState();
}

class _RemoteDialogState extends State<_RemoteDialog> {
  late SshProfile profile = widget.profiles.first;
  final field = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<SshProfile>(
          initialValue: profile,
          decoration: InputDecoration(labelText: tr('Host', 'Hôte')),
          items: [for (final p in widget.profiles) DropdownMenuItem(value: p, child: Text('${p.name} · ${p.label}'))],
          onChanged: (v) => setState(() => profile = v!),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: field,
          autofocus: true,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(labelText: widget.fieldLabel),
        ),
        if (widget.hint != null) ...[
          const SizedBox(height: 10),
          Text(widget.hint!, style: const TextStyle(fontSize: 12, color: Ide.textFaint)),
        ],
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () => field.text.trim().isEmpty ? null : Navigator.pop(context, (profile, field.text.trim())),
        child: Text(tr('Continue', 'Continuer')),
      ),
    ],
  );
}
