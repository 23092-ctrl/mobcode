# Banc de conformance Alpine

Exécute les **vraies commandes du catalogue** (celles que lance « Run » sur le
téléphone : variables résolues, étapes `prepare`, profil `/etc/profile.d`,
correctifs Node, config clangd) dans des conteneurs Alpine vierges de la même
version que l'environnement Linux de l'app.

```sh
# 1. exporter les modèles de projet réels de l'app
cd app && MOBCODE_DUMP_TEMPLATES=$PWD/../tools/conformance/.templates flutter test test/templates_dump_test.dart
# 2. lancer tout le banc (ou une liste de scénarios)
cd .. && python3 tools/conformance/run.py            # tous
python3 tools/conformance/run.py cpp-cmake node-express
```

Chaque scénario installe les paquets déclarés par les plugins, puis vérifie
code de sortie et sortie attendue. Un échec ici = un échec pour l'utilisateur
sur le téléphone. Limite : x86_64 (pas d'émulation ARM64 sur la machine de
build) — mêmes paquets et commandes, architecture différente ; proot n'est pas
en jeu (validé séparément sur l'appareil).

## Serveurs de langage

```sh
python3 tools/conformance/lsp_install.py            # tous (JOBS=6 en parallèle)
python3 tools/conformance/lsp_install.py typescript csharp
```

Pour chaque langage : conteneur Alpine vierge → `apk add` des paquets du plugin →
commande `lsp.install` → serveur sur le `PATH` → requête LSP `initialize` (avec
`init_options`, `${npmGlobalRoot}` résolu comme dans l'app) → réponse
`capabilities` attendue. Les langages sans serveur pour Alpine ARM64 (Dart, Swift,
Julia, Haskell) doivent échouer avec un message explicite, jamais en silence.
