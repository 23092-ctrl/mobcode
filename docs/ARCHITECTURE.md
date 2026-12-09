# MobCode — architecture

Éditeur de code mobile léger (Android d'abord), extensible par plugins, capable
de développer et déployer de grands projets depuis le téléphone.

## Décisions

| Sujet | Choix | Pourquoi |
|---|---|---|
| Plateforme | Android d'abord | Android permet un environnement Linux embarqué ; iOS interdit l'exécution de binaires téléchargés (iOS = mode distant seulement, plus tard). |
| UI | Flutter | Un seul code UI, rendu rapide, déjà installé. |
| Cœur | Rust (`core/`, C ABI + `dart:ffi`) | Buffer rope O(log n), recherche projet bornée, résolution des plugins/tâches : rapide et économe en batterie sur les gros projets. |
| Langages | Plugins JSON : coloration + LSP + tâches | LSP = standard qui couvre tous les langages ; un plugin est de la donnée, jamais du code exécuté à l'insu de l'utilisateur. |
| Exécution | Hybride | Petits projets : Linux local (Alpine via proot). Gros projets (Gradle, Rust release, Docker…) : workspace distant via SSH. |
| Déploiement | Plugins `deploy` | git push → CI, SSH/rsync, Docker distant, Vercel/Netlify/Firebase/Fly/Cloudflare, Kubernetes, Google Play (fastlane). |

## Arborescence

```
core/            Rust : buffer, plugin, task, search, ffi  (cargo test)
plugins/         Catalogue intégré, un dossier par plugin (plugin.json)
tools/           gen_plugins.py (source du catalogue), build_core_android.sh
app/             Application Flutter
  lib/core/        bindings FFI (+ repli Dart si la lib native est absente)
  lib/plugins/     modèle + registre de plugins
  lib/workspace/   projets, arborescence, fichiers ouverts
  lib/run/         exécution des tâches : local (pty) / distant (SSH)
  lib/lsp/         client LSP (JSON-RPC sur flux, transport local ou SSH)
  lib/ui/          écrans
docs/
```

## Format d'un plugin

```json
{
  "id": "django", "name": "Django", "kind": "framework",
  "extends": ["python"],
  "detect": ["manage.py"],
  "tasks": [
    {"id": "runserver", "label": "runserver",
     "command": "python3 manage.py runserver 0.0.0.0:8000",
     "scope": "project", "target": "auto", "background": true}
  ]
}
```

- `kind` : `language` | `framework` | `tool` (build, tests, qualité : CMake, Gradle, pnpm, Poetry…) | `deploy`.
- `categories` : domaines (web, mobile, backend, desktop, data, ai, devops, systems, embedded,
  security, game, database, docs, blockchain, scripting, tooling) pour le store.
- **Outils à la demande** : un `tool` sans `extends` (agents IA, reverse engineering, chaînes
  embarquées, Pandoc…) et toute cible `deploy` s'appliquent à n'importe quel projet ; ils
  n'apparaissent dans « Exécuter » que s'ils sont **activés** dans le store (préférence
  `activePlugins`, défaut `git` + `ssh-rsync`) ou si le projet contient un de leurs marqueurs
  (`CLAUDE.md`, `vercel.json`, `fly.toml`, `*.ino`…).
- `prepare` : étapes « vérifier puis installer » insérées avant chaque tâche (`{ check; } || run`),
  ex. `npm install` si `node_modules` manque ou date d'avant `package.json`, `.venv` + `pip install`,
  `cmake` configure (→ `compile_commands.json` pour clangd sur tout le projet).
- Paquets Alpine validés contre l'index officiel ARM64 : `python3 tools/gen_plugins.py --apk-index <dir>`
  (noms versionnés évités via `cmd:<commande>`, ex. `cmd:clangd`).
- `detect` : marqueurs de projet (`fichier`, `dossier/`, `*.ext`) ;
  `detect_contains` impose un contenu (ex. `package.json` contenant `"next"`).
- `lsp` : `command`, `args`, `install` (commande d'installation **autonome** : elle installe aussi
  son runtime — Node, Go, Java, .NET — pour marcher sur un téléphone vierge),
  `init_options` (`initializationOptions` ; `${npmGlobalRoot}` est résolu côté serveur, ex.
  TypeScript global pour un fichier JS hors projet npm). Banc : `tools/conformance/lsp_install.py`
  installe chaque serveur dans un Alpine vierge et vérifie la réponse à `initialize`.
- `packages` : paquets Alpine (`apk`) pour l'environnement local.
- Tâches : `scope` `file`|`project`, `target` `auto`|`local`|`remote`.
- Variables : `${workspace}`, `${file}`, `${fileRelative}`, `${fileBasename}`,
  `${fileStem}`, `${fileDir}`. Elles sont **toujours entre guillemets shell**
  (un nom de fichier hostile reste un seul argument). Les variables shell
  (`${PORT:-8080}`, `${HOME}`, majuscule ou opérateur) sont laissées au shell ;
  une variable inconnue en minuscules est une erreur (faute de frappe).

Fichiers non textuels : les binaires (octet NUL dans les 8 premiers Ko) s'ouvrent dans un
visualiseur hexadécimal (format détecté par nombre magique, recherche, offset) avec les tâches
d'analyse des outils de reverse engineering ; les images dans un visualiseur zoomable ; Markdown
et HTML ont un aperçu rendu (Ctrl+Shift+V).

Plugins communautaires : déposer `<id>/plugin.json` dans le dossier
`plugins/` de l'app (Paramètres → Plugins → Ouvrir le dossier). Un manifeste
invalide est signalé, jamais bloquant.

## Exécution hybride

- **Local** : shell Android via pty (`/system/bin/sh`) dès maintenant.
  Étape suivante : rootfs Alpine + `proot` livré en `jniLibs/libproot.so`
  (Android 10+ interdit d'exécuter des binaires depuis le dossier de données ;
  le dossier des bibliothèques natives est exécutable). Les paquets `packages`
  des plugins sont installés avec `apk`.
- **Distant** : profils SSH (mot de passe ou clé, stockés dans le Keystore
  Android via `flutter_secure_storage`). La tâche s'exécute dans
  `cd <chemin distant> && <commande>`. C'est la voie pour Gradle, les builds
  release, Docker, Kubernetes.
- `target: auto` : distant si un profil est associé au projet, sinon local.

## LSP

- Un serveur par langage et par projet, démarré à l'ouverture du premier fichier de ce langage
  (`lsp_manager.dart`). Synchronisation en texte complet, une fois par pause de frappe (350 ms).
- Positions LSP en UTF-16 = offsets natifs de Dart et de re_editor : aucune conversion.
- Distant : canal SSH brut (sans pty), `cd <projet> && exec "$SHELL" -lc '<serveur>'` pour avoir
  le PATH de l'utilisateur. Code de sortie 127 → « introuvable, installez-le : <commande> », avec
  un bouton qui lance l'installation sur l'hôte.
- Complétion : re_editor demande les suggestions de façon synchrone ; on sert le cache du mot courant
  filtré par la saisie et on met à jour le popup ouvert quand la réponse arrive. Jamais d'élément
  « chargement » (il avalerait la touche Entrée).
- Framing borné (64 Mo/message) et sans copie quadratique ; un serveur qui envoie n'importe quoi
  ferme la session au lieu de faire planter l'éditeur.

## Vérification

- `cargo test` (cœur, dont validation du catalogue), `flutter test` (app : LSP réels clangd/Dart, SSH, UI, modèles).
- `python3 tools/gen_plugins.py --check-alpine` : chaque paquet existe dans Alpine ARM64.
- `tools/conformance/` : les commandes réelles du catalogue exécutées dans Alpine (C, C++/CMake/clangd,
  Python/venv, Node/Express, TypeScript, React/Vite, Java/Maven, Rust, Go, PHP, Ruby, Lua, Godot lint…).

## Sécurité

- Un plugin ne s'exécute jamais seul : chaque tâche est déclenchée par l'utilisateur
  et la commande résolue est affichée avant d'être lancée.
- Secrets (mots de passe SSH, clés, tokens de déploiement) : Keystore Android uniquement,
  jamais dans les fichiers du projet ni les logs.
- Cœur Rust : aucun panic ne traverse la FFI (enveloppes JSON `{"ok":false}`).

## Feuille de route

1. **Fait** — cœur Rust (buffer, plugins, tâches, recherche), catalogue de 68 plugins,
   app : projets, arborescence, onglets, éditeur coloré, barre de touches, recherche,
   tâches locales/SSH, profils SSH, navigateur de plugins.
2. **Fait** — client LSP (`app/lib/lsp/`) : diagnostics (marge + panneau Problèmes), complétion
   (popup, snippets aplatis), aller à la définition (F12), documentation au survol. Serveur lancé
   localement (projet local) ou sur l'hôte SSH via un shell de login (projet distant). Validé contre
   clangd et le serveur d'analyse Dart en local, et clangd via SSH (conteneur Alpine).
3. Environnement Linux local (Alpine + proot), installation des paquets/LSP par plugin.
4. Git intégré (diff, staging, historique) au-dessus des tâches git.
5. Compilation du cœur Rust pour Android (`rustup target add aarch64-linux-android …`, `cargo-ndk`).
6. Aperçu web intégré (WebView sur le port du serveur de dev), redirection de port SSH.
7. Mode iOS (distant uniquement).
