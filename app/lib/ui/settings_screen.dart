import 'package:flutter/material.dart';

import '../app_services.dart';
import '../app_version.dart';
import '../core/native_core.dart';
import '../settings/global_env.dart';
import 'linux_env_screen.dart';
import 'theme/editor_themes.dart';
import 'theme/ide_theme.dart';
import '../l10n.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppServices.instance.settings;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Settings', 'Paramètres'))),
      body: ValueListenableBuilder(
        valueListenable: store,
        builder: (context, s, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            ListTile(
              leading: const Icon(Icons.translate_rounded),
              title: Text(tr('Language', 'Langue')),
              trailing: DropdownButton<String>(
                value: languageSetting,
                underline: const SizedBox(),
                items: [
                  DropdownMenuItem(value: 'system', child: Text(tr('Phone language', 'Langue du téléphone'))),
                  const DropdownMenuItem(value: 'en', child: Text('English')),
                  const DropdownMenuItem(value: 'fr', child: Text('Français')),
                ],
                onChanged: (v) {
                  if (v != null) setLanguage(v);
                },
              ),
            ),
            _Section(tr('Editor', 'Éditeur')),
            ListTile(
              title: Text(tr('Text size', 'Taille du texte')),
              subtitle: Slider(
                value: s.fontSize,
                min: 9,
                max: 28,
                divisions: 19,
                label: s.fontSize.toStringAsFixed(0),
                onChanged: (v) => store.update((x) => x.copyWith(fontSize: v)),
              ),
              trailing: Text(s.fontSize.toStringAsFixed(0), style: Ide.code(size: 14)),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Ide.editor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Ide.divider),
              ),
              child: Text.rich(
                TextSpan(
                  style: Ide.code(size: s.fontSize, color: const Color(0xFFBCBEC4)),
                  children: const [
                    TextSpan(
                      text: 'fun ',
                      style: TextStyle(color: Color(0xFFCF8E6D)),
                    ),
                    TextSpan(
                      text: 'main',
                      style: TextStyle(color: Color(0xFF56A8F5)),
                    ),
                    TextSpan(text: '() { '),
                    TextSpan(
                      text: 'println',
                      style: TextStyle(color: Color(0xFF56A8F5)),
                    ),
                    TextSpan(text: '('),
                    TextSpan(
                      text: '"Hello"',
                      style: TextStyle(color: Color(0xFF6AAB73)),
                    ),
                    TextSpan(text: ') } '),
                    TextSpan(
                      text: '// -> != =>',
                      style: TextStyle(color: Color(0xFF7A7E85)),
                    ),
                  ],
                ),
              ),
            ),
            SwitchListTile(
              title: Text(tr('Word wrap', 'Retour à la ligne automatique')),
              subtitle: Text(tr('Long lines wrap instead of scrolling', 'Les longues lignes passent à la ligne au lieu de défiler')),
              value: s.wordWrap,
              onChanged: (v) => store.update((x) => x.copyWith(wordWrap: v)),
            ),
            SwitchListTile(
              title: Text(tr('Line numbers', 'Numéros de ligne')),
              value: s.lineNumbers,
              onChanged: (v) => store.update((x) => x.copyWith(lineNumbers: v)),
            ),
            SwitchListTile(
              title: Text(tr('Auto-close brackets', 'Fermeture automatique des paires')),
              subtitle: const Text('( ) [ ] { } " " \' \''),
              value: s.autoCloseBrackets,
              onChanged: (v) => store.update((x) => x.copyWith(autoCloseBrackets: v)),
            ),
            ListTile(
              title: Text(tr('Default indentation', 'Indentation par défaut')),
              subtitle: Text(tr('Used when the file doesn\'t reveal it', 'Utilisée quand le fichier ne permet pas de la détecter')),
              trailing: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 2, label: Text('2')),
                  ButtonSegment(value: 4, label: Text('4')),
                  ButtonSegment(value: 8, label: Text('8')),
                ],
                selected: {s.tabSize},
                onSelectionChanged: (v) => store.update((x) => x.copyWith(tabSize: v.first)),
              ),
            ),
            _Section(tr('Files', 'Fichiers')),
            SwitchListTile(
              title: Text(tr('Auto save', 'Enregistrement automatique')),
              subtitle: Text(tr('After a typing pause and when leaving the app', 'Après une pause de frappe et en quittant l\'app')),
              value: s.autoSave,
              onChanged: (v) => store.update((x) => x.copyWith(autoSave: v)),
            ),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: Text(tr('Editor theme', 'Thème de l\'éditeur')),
              subtitle: Text(editorThemeById(s.editorTheme).label),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EditorThemeScreen())),
            ),
            SwitchListTile(
              title: Text(tr('Format on save', 'Formater à l\'enregistrement')),
              subtitle: Text(tr('Through the language server (Prettier, gofmt, rustfmt, clang-format…)', 'Via le serveur de langage (Prettier, gofmt, rustfmt, clang-format…)')),
              value: s.formatOnSave,
              onChanged: (v) => store.update((x) => x.copyWith(formatOnSave: v)),
            ),
            _Section(tr('Run', 'Exécution')),
            ListTile(
              leading: const Icon(Icons.terminal_rounded),
              title: Text(tr('Linux environment', 'Environnement Linux')),
              subtitle: Text(tr('Python, Node, git, compilers, language servers', 'Python, Node, git, compilateurs, serveurs de langage')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinuxEnvScreen())),
            ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: Text(tr('Global variables', 'Variables globales')),
              subtitle: Text(tr('API keys (AI agents, cloud) available in every project', 'Clés API (agents IA, cloud) disponibles dans tous les projets')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GlobalEnvScreen())),
            ),
            _Section(tr('About', 'À propos')),
            ListTile(
              title: const Text('MobCode $appVersion'),
              subtitle: Text(
                tr('${AppServices.instance.registry.length} plugins · ${NativeCore.available ? 'native core (Rust)' : 'Dart core'}\nJetBrains Mono font (SIL OFL 1.1)', '${AppServices.instance.registry.length} plugins · cœur ${NativeCore.available ? 'natif (Rust)' : 'Dart'}\n'
                'Police JetBrains Mono (SIL OFL 1.1)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  const _Section(this.title);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(title.toUpperCase(), style: Ide.label.copyWith(color: Ide.accent)),
  );
}

/// Editor for [GlobalEnv]: one `KEY=valeur` per line.
class GlobalEnvScreen extends StatefulWidget {
  const GlobalEnvScreen({super.key});
  @override
  State<GlobalEnvScreen> createState() => _GlobalEnvScreenState();
}

class _GlobalEnvScreenState extends State<GlobalEnvScreen> {
  final _text = TextEditingController();
  bool _loaded = false;
  bool _hidden = true;

  @override
  void initState() {
    super.initState();
    GlobalEnv.readText().then((t) {
      if (!mounted) return;
      setState(() {
        _text.text = t.isEmpty ? _example : t;
        _loaded = true;
      });
    });
  }

  static String get _example => tr('# One variable per line: KEY=value (a project can override them in .mobcode/env)\n# ANTHROPIC_API_KEY=sk-ant-...\n# OPENAI_API_KEY=sk-...\n# GEMINI_API_KEY=...\n# GITHUB_TOKEN=ghp_...\n', '# Une variable par ligne : CLE=valeur (le projet peut les redéfinir dans .mobcode/env)\n'
      '# ANTHROPIC_API_KEY=sk-ant-...\n'
      '# OPENAI_API_KEY=sk-...\n'
      '# GEMINI_API_KEY=...\n'
      '# GITHUB_TOKEN=ghp_...\n');

  Future<void> _save() async {
    await GlobalEnv.writeText(_text.text);
    if (!mounted) return;
    final n = parseEnvFile(_text.text).length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('$n variable(s) saved', '$n variable(s) enregistrée(s)'))));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final keys = parseEnvFile(_text.text).keys.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Global variables', 'Variables globales')),
        actions: [
          IconButton(
            tooltip: _hidden ? tr('Show values', 'Afficher les valeurs') : tr('Hide values', 'Masquer les valeurs'),
            onPressed: () => setState(() => _hidden = !_hidden),
            icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
          ),
          TextButton(onPressed: _loaded ? _save : null, child: Text(tr('Save', 'Enregistrer'))),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  tr('Exported to every task (Run, AI agents, deployment), locally and on SSH hosts. Kept in the app\'s private storage, never in your projects.', 'Exportées dans chaque tâche (Run, agents IA, déploiement), localement et sur les hôtes SSH. '
                  'Stockées dans le stockage privé de l\'app, jamais dans vos projets.'),
                  style: TextStyle(color: Ide.textMuted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                if (_hidden)
                  InkWell(
                    onTap: () => setState(() => _hidden = false),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Ide.panel, borderRadius: BorderRadius.circular(8)),
                      child: Text(
                        keys.isEmpty ? tr('No variables — tap to edit', 'Aucune variable — touchez pour modifier') : keys.map((k) => '$k=••••••').join('\n'),
                        style: Ide.code(size: 13),
                      ),
                    ),
                  )
                else
                  TextField(
                    controller: _text,
                    maxLines: null,
                    minLines: 10,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.visiblePassword,
                    style: Ide.code(size: 13),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(border: OutlineInputBorder()),
                  ),
              ],
            ),
    );
  }
}

/// Picks the code colour scheme, each shown on a real snippet.
class EditorThemeScreen extends StatelessWidget {
  const EditorThemeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppServices.instance.settings;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Editor theme', 'Thème de l\'éditeur'))),
      body: ValueListenableBuilder(
        valueListenable: store,
        builder: (context, s, _) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final t in editorThemes)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => store.update((x) => x.copyWith(editorTheme: t.id)),
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: s.editorTheme == t.id ? Ide.accent : Ide.border, width: s.editorTheme == t.id ? 2 : 1),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.label,
                                style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                            ),
                            if (s.editorTheme == t.id) const Icon(Icons.check_circle_rounded, color: Ide.accent, size: 20),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text.rich(_sample(t), style: Ide.code(size: 12.5)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static TextSpan _sample(EditorTheme t) {
    TextStyle k(String key) => (t.syntax[key] ?? const TextStyle()).copyWith(color: t.syntax[key]?.color ?? t.text);
    return TextSpan(
      style: TextStyle(color: t.text),
      children: [
        TextSpan(text: tr('// Computes the total\n', '// Calcule le total\n'), style: k('comment')),
        TextSpan(text: 'fun ', style: k('keyword')),
        TextSpan(text: 'total', style: k('title')),
        const TextSpan(text: '(items: '),
        TextSpan(text: 'List', style: k('type')),
        const TextSpan(text: ') = items.sum() + '),
        TextSpan(text: '42', style: k('number')),
        const TextSpan(text: '\nval '),
        const TextSpan(text: 'msg = '),
        TextSpan(text: '"Hello"', style: k('string')),
      ],
    );
  }
}
