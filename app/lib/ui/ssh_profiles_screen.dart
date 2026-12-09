import 'package:flutter/material.dart';

import '../app_services.dart';
import '../run/ssh_profiles.dart';
import 'theme/ide_theme.dart';
import 'widgets/ide_widgets.dart';

class SshProfilesScreen extends StatefulWidget {
  const SshProfilesScreen({super.key});
  @override
  State<SshProfilesScreen> createState() => _SshProfilesScreenState();
}

class _SshProfilesScreenState extends State<SshProfilesScreen> {
  List<SshProfile> profiles = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await AppServices.instance.ssh.list();
    if (mounted) setState(() => profiles = p);
  }

  Future<void> _edit([SshProfile? existing]) async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => SshProfileEditor(existing: existing)));
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hôtes SSH')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Ajouter un hôte'),
      ),
      body: profiles.isEmpty
          ? const EmptyState(
              icon: Icons.dns_outlined,
              title: 'Aucun hôte SSH',
              message:
                  'Ajoutez un serveur, un VPS ou votre PC pour éditer des dépôts distants, '
                  'compiler les gros projets et déployer, sans rien copier sur le téléphone.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                for (final p in profiles)
                  IdeCard(
                    margin: const EdgeInsets.only(bottom: 8),
                    onTap: () => _edit(p),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color(0xFF2AACB8).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.dns_rounded, color: Color(0xFF2AACB8)),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(p.label, style: Ide.code(size: 12, color: Ide.textFaint)),
                            ],
                          ),
                        ),
                        Pill(
                          p.useKey ? 'Clé' : 'Mot de passe',
                          icon: p.useKey ? Icons.key_rounded : Icons.password_rounded,
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right_rounded, color: Ide.textFaint),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class SshProfileEditor extends StatefulWidget {
  final SshProfile? existing;
  const SshProfileEditor({super.key, this.existing});
  @override
  State<SshProfileEditor> createState() => _SshProfileEditorState();
}

class _SshProfileEditorState extends State<SshProfileEditor> {
  late final e = widget.existing;
  late final _name = TextEditingController(text: e?.name ?? '');
  late final _host = TextEditingController(text: e?.host ?? '');
  late final _port = TextEditingController(text: '${e?.port ?? 22}');
  late final _user = TextEditingController(text: e?.user ?? '');
  final _secret = TextEditingController();
  late bool useKey = e?.useKey ?? false;
  String? status;
  bool? statusOk; // null = neutral info
  bool busy = false;

  SshProfile? _build() {
    final port = int.tryParse(_port.text.trim());
    if (_host.text.trim().isEmpty || _user.text.trim().isEmpty || port == null || port < 1 || port > 65535) {
      setState(() {
        status = 'Hôte, utilisateur et port (1-65535) sont requis';
        statusOk = false;
      });
      return null;
    }
    return SshProfile(
      id: e?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim().isEmpty ? _host.text.trim() : _name.text.trim(),
      host: _host.text.trim(),
      port: port,
      user: _user.text.trim(),
      useKey: useKey,
    );
  }

  Future<void> _save({bool test = false}) async {
    final p = _build();
    if (p == null) return;
    if (e == null && _secret.text.isEmpty) {
      setState(() {
        status = useKey ? 'Collez la clé privée (PEM / OpenSSH)' : 'Mot de passe requis';
        statusOk = false;
      });
      return;
    }
    setState(() {
      busy = true;
      status = null;
    });
    await AppServices.instance.ssh.save(p, secret: _secret.text.isEmpty ? null : _secret.text);
    if (test) {
      try {
        final client = await AppServices.instance.ssh.connect(p);
        final out = String.fromCharCodes(await client.run('uname -srm && whoami'));
        client.close();
        setState(() {
          status = 'Connecté : ${out.trim()}';
          statusOk = true;
        });
      } catch (err) {
        setState(() {
          status = '$err';
          statusOk = false;
        });
      }
      setState(() => busy = false);
      return;
    }
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer « ${e!.name} » ?'),
        content: const Text(
          'Le profil et son secret sont effacés du téléphone. Les projets liés devront être reconfigurés.',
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
    if (ok != true) return;
    await AppServices.instance.ssh.delete(e!.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(
        title: Text(e == null ? 'Nouvel hôte' : e!.name),
        actions: [
          if (e != null)
            IconButton(tooltip: 'Supprimer', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: const BorderSide(color: Ide.divider),
                  ),
                  onPressed: busy ? null : () => _save(test: true),
                  icon: const Icon(Icons.wifi_tethering_rounded),
                  label: const Text('Tester'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: busy ? null : () => _save(),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Enregistrer'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const IdeSection('Connexion', padding: EdgeInsets.fromLTRB(0, 16, 0, 10)),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom', hintText: 'VPS production, PC du bureau…'),
          ),
          gap,
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _host,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Hôte', hintText: 'exemple.com ou 192.168.1.10'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port'),
                ),
              ),
            ],
          ),
          gap,
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Utilisateur'),
          ),
          const IdeSection('Authentification', padding: EdgeInsets.fromLTRB(0, 24, 0, 10)),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Mot de passe'), icon: Icon(Icons.password_rounded)),
              ButtonSegment(value: true, label: Text('Clé privée'), icon: Icon(Icons.key_rounded)),
            ],
            selected: {useKey},
            onSelectionChanged: (s) => setState(() => useKey = s.first),
          ),
          gap,
          TextField(
            controller: _secret,
            obscureText: !useKey,
            maxLines: useKey ? 6 : 1,
            autocorrect: false,
            style: useKey ? Ide.code(size: 11.5) : null,
            decoration: InputDecoration(
              labelText: useKey ? 'Clé privée (-----BEGIN …)' : 'Mot de passe',
              helperText: e == null
                  ? 'Chiffré dans le Keystore Android, jamais affiché ni exporté'
                  : 'Laisser vide pour conserver le secret actuel',
            ),
          ),
          if (e != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await AppServices.instance.ssh.forgetHostKey(e!.id);
                  setState(() {
                    status = 'Clé d\'hôte oubliée : elle sera mémorisée à la prochaine connexion';
                    statusOk = null;
                  });
                },
                icon: const Icon(Icons.fingerprint_rounded, size: 18),
                label: const Text('Oublier la clé d\'hôte mémorisée'),
              ),
            ),
          if (busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator(minHeight: 2)),
          if (status != null)
            Container(
              margin: const EdgeInsets.only(top: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (statusOk == null ? Ide.info : (statusOk! ? Ide.success : Ide.error)).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (statusOk == null ? Ide.info : (statusOk! ? Ide.success : Ide.error)).withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    statusOk == null
                        ? Icons.info_outline_rounded
                        : (statusOk! ? Icons.check_circle_rounded : Icons.error_outline_rounded),
                    size: 20,
                    color: statusOk == null ? Ide.info : (statusOk! ? Ide.success : Ide.error),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(status!, style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
