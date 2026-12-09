# MobCode

Éditeur de code mobile léger (Android) pour développer **et déployer** de vrais
projets depuis un téléphone : plugins pour les langages, frameworks et cibles
de déploiement, exécution locale ou sur un hôte SSH pour les gros projets.

- `core/` : cœur Rust (buffer rope, plugins, tâches, recherche) exposé en C ABI.
- `plugins/` : catalogue intégré (36 langages, 20 frameworks, 12 cibles de déploiement).
- `app/` : application Flutter.
- `docs/ARCHITECTURE.md` : décisions, format des plugins, feuille de route.

## Ce que fait la version actuelle

- Projets **locaux** (stockage de l'app) et **distants** (dépôt sur un serveur,
  édité via SFTP : rien n'est copié sur le téléphone ; recherche et ouverture rapide
  exécutées côté serveur).
- Éditeur optimisé gros fichiers (re_editor), coloration pour tous les langages
  du catalogue, onglets, rechercher/remplacer, barre de symboles au-dessus du clavier,
  enregistrement atomique.
- Recherche dans le projet, ouverture rapide floue (Ctrl+P). En distant : ripgrep, GNU grep
  ou find+grep POSIX selon ce que l'hôte possède (BusyBox/Alpine compris).
- **Intelligence de code (LSP)** : erreurs en direct dans la marge et le panneau Problèmes,
  autocomplétion, aller à la définition (F12), documentation du symbole. Le serveur de langage
  tourne sur l'hôte SSH pour les projets distants ; s'il manque, l'app propose de l'installer.
- Tâches des plugins (run/build/test/dev server/deploy) dans un terminal intégré,
  en local (pty) ou sur l'hôte SSH ; la commande exacte est toujours montrée avant
  exécution ; variables de déploiement dans `.mobcode/env`.
- Profils SSH (mot de passe ou clé) stockés dans le Keystore, clé d'hôte épinglée
  à la première connexion (refus en cas de changement).

## Développer

```sh
cd core && cargo test                 # cœur Rust
python3 tools/gen_plugins.py          # régénère plugins/ + app/assets/plugins_bundle.json
cd app && flutter test && flutter run # application (tests e2e LSP auto-ignorés si clangd/dart absents)
# Tests distants (SFTP, LSP via SSH, tâches) contre un conteneur jetable :
#   voir l'en-tête de app/test/lsp_remote_e2e_test.dart
tools/build_core_android.sh           # (optionnel) cœur natif pour Android
```
