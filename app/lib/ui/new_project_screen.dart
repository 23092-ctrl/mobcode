import 'package:flutter/material.dart';

import '../app_services.dart';
import '../run/ssh_profiles.dart';
import '../workspace/project_fs.dart';
import '../workspace/projects.dart';
import '../workspace/templates.dart';
import 'theme/ide_theme.dart';
import 'widgets/file_icon.dart';
import '../l10n.dart';

/// New project from a template, on the phone or directly on an SSH host
/// (where the toolchains live). Pops `(project, fileToOpen)`.
class NewProjectScreen extends StatefulWidget {
  const NewProjectScreen({super.key});
  @override
  State<NewProjectScreen> createState() => _NewProjectScreenState();
}

class _NewProjectScreenState extends State<NewProjectScreen> {
  final _name = TextEditingController(text: tr('my-project', 'mon-projet'));
  ProjectTemplate template = projectTemplates[1];
  List<SshProfile> profiles = const [];
  SshProfile? host; // null = phone
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    AppServices.instance.ssh.list().then((p) {
      if (mounted) setState(() => profiles = p);
    });
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    final invalid = ProjectStore.validateName(name);
    if (invalid != null) return setState(() => error = invalid);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final store = AppServices.instance.projects;
      final (Project, String?) result;
      if (host == null) {
        result = await store.createLocal(name, template: template);
      } else {
        final client = await AppServices.instance.ssh.connect(host!);
        final home = await SftpFs.open(client, '.');
        try {
          result = await store.createRemote(name, host!.id, home, name, template);
        } finally {
          await home.close();
        }
      }
      if (mounted) Navigator.pop(context, result);
    } on ArgumentError catch (e) {
      setState(() => error = '${e.message}');
    } catch (e) {
      setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('New project', 'Nouveau projet'))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: busy ? null : _create,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.check_rounded),
            label: Text(busy ? tr('Creating…', 'Création…') : tr('Create “${template.name}”', 'Créer « ${template.name} »')),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            autocorrect: false,
            style: const TextStyle(fontSize: 16),
            onChanged: (_) => setState(() => error = null),
            decoration: InputDecoration(labelText: tr('Project name', 'Nom du projet'), errorText: error),
          ),
          const SizedBox(height: 20),
          Text(tr('LOCATION', 'EMPLACEMENT'), style: Ide.label),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.phone_android_rounded, size: 16),
                label: Text(tr('Phone', 'Téléphone')),
                selected: host == null,
                onSelected: (_) => setState(() => host = null),
              ),
              for (final p in profiles)
                ChoiceChip(
                  avatar: const Icon(Icons.cloud_outlined, size: 16),
                  label: Text(p.name),
                  selected: host?.id == p.id,
                  onSelected: (_) => setState(() => host = p),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            host == null
                ? tr('Files live on the phone. Heavy builds can run on a linked host later.', 'Fichiers sur le téléphone. Les builds lourds peuvent s\'exécuter sur un hôte associé plus tard.')
                : tr('Created in ~/${_name.text.trim()} on ${host!.label}. Uses the host\'s compilers and language servers.', 'Créé dans ~/${_name.text.trim()} sur ${host!.label}. Compilateurs et serveurs de langage de l\'hôte utilisés.'),
            style: const TextStyle(fontSize: 12, color: Ide.textFaint),
          ),
          const SizedBox(height: 22),
          Text(tr('TEMPLATE', 'MODÈLE'), style: Ide.label),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              final cols = (box.maxWidth / 170).floor().clamp(2, 5);
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.25,
                children: [
                  for (final t in projectTemplates)
                    _TemplateCard(template: t, selected: t == template, onTap: () => setState(() => template = t)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  final ProjectTemplate template;
  final bool selected;
  final VoidCallback onTap;
  const _TemplateCard({required this.template, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? Ide.accentSoft : Ide.panel,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? Ide.accent : Ide.divider, width: selected ? 1.5 : 1),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FileIcon(template.iconFile, size: 28),
            const Spacer(),
            Text(template.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(
              template.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: Ide.textFaint),
            ),
          ],
        ),
      ),
    ),
  );
}
