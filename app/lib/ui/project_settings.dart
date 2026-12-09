import 'package:flutter/material.dart';

import '../app_services.dart';
import '../run/ssh_profiles.dart';
import '../workspace/projects.dart';
import 'ssh_profiles_screen.dart';
import 'theme/ide_theme.dart';
import 'widgets/ide_widgets.dart';
import '../l10n.dart';

/// Links a project to an SSH host so heavy tasks (Gradle, release builds,
/// Docker, deploys) run there, in the given remote directory.
class ProjectSettingsScreen extends StatefulWidget {
  final Project project;
  const ProjectSettingsScreen({super.key, required this.project});
  @override
  State<ProjectSettingsScreen> createState() => _ProjectSettingsScreenState();
}

class _ProjectSettingsScreenState extends State<ProjectSettingsScreen> {
  List<SshProfile> profiles = const [];
  String? profileId;
  late final _path = TextEditingController(text: widget.project.remotePath ?? '~/${widget.project.name}');

  @override
  void initState() {
    super.initState();
    profileId = widget.project.sshProfileId;
    _load();
  }

  Future<void> _load() async {
    final p = await AppServices.instance.ssh.list();
    if (mounted) setState(() => profiles = p);
  }

  Future<void> _save() async {
    final project = profileId == null
        ? widget.project.copyWith(unlink: true)
        : widget.project.copyWith(sshProfileId: profileId, remotePath: _path.text.trim());
    await AppServices.instance.projects.save(project);
    if (mounted) Navigator.pop(context, project);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.project;
    const muted = TextStyle(fontSize: 13, color: Ide.textMuted, height: 1.4);
    return Scaffold(
      appBar: AppBar(title: Text(p.name)),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: _save,
            icon: const Icon(Icons.check_rounded),
            label: Text(tr('Save', 'Enregistrer')),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          IdeCard(
            margin: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Icon(p.isRemote ? Icons.cloud_rounded : Icons.phone_android_rounded, color: Ide.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.isRemote ? tr('Remote project', 'Projet distant') : tr('Local project', 'Projet local'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        p.isRemote ? tr('Files edited on the host over SFTP', 'Fichiers édités sur l\'hôte via SFTP') : p.localPath!,
                        style: Ide.code(size: 11.5, color: Ide.textFaint),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IdeSection(tr('Run host', 'Hôte d\'exécution'), padding: EdgeInsets.fromLTRB(0, 24, 0, 8)),
          Text(
            tr('Tasks marked ☁ (Android/iOS builds, Docker, training, deployments) run on this host. Sync code with git: push from the phone, pull on the server.', 'Les tâches marquées ☁ (builds Android/iOS, Docker, entraînements, déploiements) s\'exécutent '
            'sur cet hôte. Synchronisez le code avec git : push depuis le téléphone, pull sur le serveur.'),
            style: muted,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: profileId,
            decoration: InputDecoration(labelText: tr('SSH profile', 'Profil SSH')),
            items: [
              if (!p.isRemote) DropdownMenuItem(value: null, child: Text(tr('None (everything on the phone)', 'Aucun (tout sur le téléphone)'))),
              for (final s in profiles) DropdownMenuItem(value: s.id, child: Text('${s.name} · ${s.label}')),
            ],
            onChanged: p.isRemote ? null : (v) => setState(() => profileId = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _path,
            enabled: profileId != null && !p.isRemote,
            decoration: InputDecoration(labelText: tr('Project folder on the host', 'Dossier du projet sur l\'hôte')),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SshProfilesScreen()));
                _load();
              },
              icon: const Icon(Icons.dns_outlined, size: 18),
              label: Text(tr('Manage SSH hosts', 'Gérer les hôtes SSH')),
            ),
          ),
          IdeSection(tr('Deployment variables', 'Variables de déploiement'), padding: EdgeInsets.fromLTRB(0, 20, 0, 8)),
          Text(
            tr('Create .mobcode/env at the project root, one KEY=value per line. These variables are exported to every task.', 'Créez .mobcode/env à la racine du projet, une ligne CLE=valeur. Ces variables sont exportées '
            'pour toutes les tâches.'),
            style: muted,
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Ide.editor,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Ide.divider),
            ),
            child: Text(
              'DEPLOY_HOST=deploy@monserveur.fr\nDEPLOY_PATH=/srv/app\nDEPLOY_RESTART=sudo systemctl restart app\n'
              'IMAGE=ghcr.io/moi/app:latest',
              style: Ide.code(size: 12, color: Ide.textMuted),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 16, color: Ide.warning),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Never put a password there: use an SSH key or your CI secrets.', 'N\'y mettez jamais de mot de passe : utilisez une clé SSH ou les secrets de votre CI.'),
                  style: TextStyle(fontSize: 12.5, color: Ide.textMuted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
