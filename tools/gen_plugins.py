#!/usr/bin/env python3
"""Generate the built-in plugin catalog (plugins/<id>/plugin.json).

The catalog is source data: edit this file and re-run it, or add a
hand-written plugins/<id>/plugin.json for a community plugin.
"""
import json, os, shutil, sys

ROOT = os.path.join(os.path.dirname(__file__), "..", "plugins")

def T(id, label, command, scope="project", target="auto", background=False):
    t = {"id": id, "label": label, "command": command, "scope": scope, "target": target}
    if background:
        t["background"] = True
    return t

# Godot serves GDScript LSP over TCP (editor --lsp-port). This bridge starts
# a headless editor if none is listening, then pumps stdio <-> TCP. Runs where
# Godot is installed (the SSH host); on the phone it reports Godot missing.
GODOT_LSP_BRIDGE = (
    "import os,socket,subprocess,sys,threading,time\n"
    "port=int(os.environ.get('GODOT_LSP_PORT','6005'));g=os.environ.get('GODOT','godot')\n"
    "def conn():\n"
    "  try: return socket.create_connection(('127.0.0.1',port),timeout=1)\n"
    "  except OSError: return None\n"
    "s=conn()\n"
    "if s is None:\n"
    "  try: subprocess.Popen([g,'--headless','--editor','--path','.','--lsp-port',str(port)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n"
    "  except FileNotFoundError: sys.stderr.write('Godot introuvable : installez Godot 4 sur cet hote (variable GODOT)\\n');sys.exit(127)\n"
    "  for _ in range(90):\n"
    "    time.sleep(1);s=conn()\n"
    "    if s: break\n"
    "if s is None: sys.exit(1)\n"
    "s.settimeout(None)\n"
    "def up():\n"
    "  while True:\n"
    "    b=sys.stdin.buffer.read1(65536)\n"
    "    if not b: break\n"
    "    s.sendall(b)\n"
    "threading.Thread(target=up,daemon=True).start()\n"
    "while True:\n"
    "  d=s.recv(65536)\n"
    "  if not d: break\n"
    "  sys.stdout.buffer.write(d);sys.stdout.buffer.flush()\n"
)

def inst(apk, other):
    """Install command that works on the phone's Alpine (apk) and on a
    regular server (the other package manager)."""
    return f"if command -v apk >/dev/null; then apk add --no-cache {apk}; else {other}; fi"

def P(label, check, run):
    return {"label": label, "check": check, "run": run}


def smart_run(compiler, ext, flags, libs=""):
    """Run for C/C++ that follows the project's build system: CMake (configure
    if needed, build, run the project's executable), Make, or — without a
    build system — every source of the file's folder with include dirs (only
    the file itself when several sources define main())."""
    return (
        "if [ -f CMakeLists.txt ]; then "
        "{ [ -f build/build.ninja ] || [ -f build/Makefile ]; } || "
        "cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON || exit $?; "
        "ln -sf build/compile_commands.json compile_commands.json 2>/dev/null; "
        "cmake --build build -j\"$(nproc)\" || exit $?; "
        "exe=$(find build -maxdepth 3 -type f -perm -100 ! -path '*CMakeFiles*' ! -name '*.so*' ! -name '*.a' "
        "! -name '*test*' ! -name '*Test*' ! -name '*.sh' ! -name '*.py'); "
        "pick=$(echo \"$exe\" | grep -m1 \"/$(basename \"$PWD\")$\" || echo \"$exe\" | head -n1); "
        "[ -n \"$pick\" ] || { echo 'Aucun exécutable produit par CMake (bibliothèque seule ?)'; exit 1; }; "
        "printf '\\033[36m▶ %s\\033[0m\\n' \"$pick\"; \"./$pick\"; "
        "elif [ -f Makefile ] || [ -f makefile ]; then make -j\"$(nproc)\"; "
        "else d=${fileDir}; "
        f"if [ \"$(grep -lE '(^|[^a-zA-Z_])main[[:space:]]*\\(' \"$d\"/*.{ext} 2>/dev/null | wc -l)\" -gt 1 ]; then set -- ${{file}}; "
        f"else set -- \"$d\"/*.{ext}; fi; "
        f"{compiler} {flags} -I\"$d\" -I\"$d/include\" -Iinclude -I\"$d/../include\" \"$@\" -o /tmp/${{fileStem}} {libs}"
        "&& /tmp/${fileStem}; fi"
    )

def lang(id, name, ext, hl, line=None, block=None, lsp=None, install=None, args=None,
         packages=(), tasks=(), filenames=(), detect=(), desc=""):
    m = {"id": id, "name": name, "kind": "language", "version": "1.0.0",
         "description": desc or f"Support du langage {name}",
         "extensions": list(ext), "highlight": hl, "comment": {}}
    if filenames: m["filenames"] = list(filenames)
    if detect: m["detect"] = list(detect)
    if line: m["comment"]["line"] = line
    if block: m["comment"]["block"] = list(block)
    if lsp:
        m["lsp"] = {"command": lsp, "args": list(args or [])}
        if install: m["lsp"]["install"] = install
    m["packages"] = list(packages)
    m["tasks"] = list(tasks)
    return m

def fw(id, name, extends, detect, tasks, contains=None, packages=(), desc=""):
    m = {"id": id, "name": name, "kind": "framework", "version": "1.0.0",
         "description": desc or f"Framework {name}", "extends": list(extends),
         "detect": list(detect), "packages": list(packages), "tasks": list(tasks)}
    if contains: m["detect_contains"] = contains
    return m

def dep(id, name, tasks, packages=(), desc="", detect=(), prepare=()):
    """Deploy target. Shown in Run when activated in the store, or when the
    project has one of its `detect` markers (vercel.json, fly.toml…)."""
    m = {"id": id, "name": name, "kind": "deploy", "version": "1.0.0",
         "description": desc, "packages": list(packages), "tasks": list(tasks)}
    if detect: m["detect"] = list(detect)
    if prepare: m["prepare"] = list(prepare)
    return m

C = ("/*", "*/")
# PHP: Alpine's `composer` depends on php85 (which provides `php`), so the whole
# toolchain uses 8.5, with the extensions real projects expect (Laravel,
# Symfony, WordPress: mbstring, PDO drivers, intl, XML/DOM, zip, gd…).
PHP_EXT = ["ctype", "curl", "dom", "fileinfo", "iconv", "intl", "mbstring", "openssl", "pdo", "pdo_mysql",
           "pdo_pgsql", "pdo_sqlite", "sqlite3", "mysqli", "session", "simplexml", "tokenizer", "xml",
           "xmlreader", "xmlwriter", "zip", "phar", "bcmath", "gd", "sodium", "pcntl", "posix", "exif"]
PHP_PACKAGES = ["php85", "composer", "git", "unzip"] + [f"php85-{e}" for e in PHP_EXT]
PHP_SERVE = 'd=.; [ -d public ] && d=public; php -S 0.0.0.0:${PORT:-8000} -t "$d"'
# The preview opens the last URL printed: print the open file's URL once the
# server is up, so "Aperçu" shows that page rather than the site root.
PHP_PAGE = ('( sleep 1; printf "\\n▶ Aperçu : http://127.0.0.1:${PORT:-8000}/%s\\n" ${fileBasename} ) & '
            'exec php -S 0.0.0.0:${PORT:-8000} -t ${fileDir}')
LANGS = [
    lang("python", "Python", ["py", "pyi", "pyw"], "python", "#", ('"""', '"""'),
         "pylsp", inst("py3-lsp-server", "python3 -m pip install --user python-lsp-server"), [], ["python3", "py3-pip"],
         [T("run", "Exécuter le fichier", "python3 ${file}", "file"),
          T("test", "Tests (pytest)", "python3 -m pytest"),
          T("venv", "Créer un venv", "python3 -m venv .venv && . .venv/bin/activate && pip install -r requirements.txt")],
         detect=["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]),
    lang("javascript", "JavaScript", ["js", "mjs", "cjs", "jsx"], "javascript", "//", C,
         "typescript-language-server", "npm i -g typescript typescript-language-server", ["--stdio"],
         ["nodejs", "npm"],
         [T("run", "Exécuter avec Node", "node ${file}", "file"),
          T("install", "npm install", "npm install"),
          T("test", "npm test", "npm test")],
         detect=["package.json"]),
    lang("typescript", "TypeScript", ["ts", "tsx", "mts", "cts"], "typescript", "//", C,
         "typescript-language-server", "npm i -g typescript typescript-language-server", ["--stdio"],
         ["nodejs", "npm"],
         [T("run", "Exécuter (tsx)", "npx --yes tsx ${file}", "file"),
          T("check", "Vérifier les types", "npx tsc --noEmit")],
         detect=["tsconfig.json"]),
    lang("rust", "Rust", ["rs"], "rust", "//", C, "rust-analyzer", inst("rust-analyzer", "rustup component add rust-analyzer"), [],
         ["rust", "cargo"],
         [T("build", "cargo build", "cargo build"), T("run", "cargo run", "cargo run"),
          T("test", "cargo test", "cargo test"), T("release", "Build release", "cargo build --release", target="remote")],
         detect=["Cargo.toml"]),
    lang("go", "Go", ["go"], "go", "//", C, "gopls", inst("gopls", "go install golang.org/x/tools/gopls@latest"), [],
         ["go"],
         [T("run", "go run", "go run ."), T("build", "go build", "go build ./..."), T("test", "go test", "go test ./...")],
         filenames=["go.mod", "go.sum"], detect=["go.mod"]),
    lang("java", "Java", ["java"], "java", "//", C, "jdtls", inst("jdtls", "echo 'Installez jdtls : https://github.com/eclipse-jdtls/eclipse.jdt.ls'"), [], ["openjdk21", "maven"],
         [T("run", "Exécuter le fichier", "java ${file}", "file")], detect=["pom.xml"]),
    lang("kotlin", "Kotlin", ["kt", "kts"], "kotlin", "//", C, "kotlin-language-server", None, [], ["openjdk21"],
         [T("run", "Exécuter le script", "kotlinc -script ${file}", "file")]),
    lang("c", "C", ["c", "h"], "c", "//", C, "clangd", inst("cmd:clangd", "sudo apt-get install -y clangd"), [], ["build-base", "gdb"],
         [T("run", "Compiler et exécuter (projet)", smart_run("cc", "c", "-std=c17 -Wall -g", "-lm "), "file"),
          T("run-file", "Compiler et exécuter ce fichier seul", "cc -std=c17 -Wall -I. -Iinclude ${file} -o /tmp/${fileStem} -lm && /tmp/${fileStem}", "file"),
          T("strict", "Vérifier (avertissements stricts)", "cc -std=c17 -Wall -Wextra -Wpedantic -fsyntax-only ${file}", "file"),
          T("debug", "Déboguer (gdb)", "cc -std=c17 -g -O0 ${file} -o /tmp/${fileStem} -lm && gdb -q /tmp/${fileStem}", "file")],
         detect=["Makefile", "CMakeLists.txt"]),
    lang("cpp", "C++", ["cpp", "cc", "cxx", "hpp", "hh", "hxx"], "cpp", "//", C, "clangd", inst("cmd:clangd", "sudo apt-get install -y clangd"), [],
         ["build-base", "cmake", "samurai", "gdb"],
         [T("run", "Compiler et exécuter (projet)", smart_run("c++", "cpp", "-std=c++20 -Wall -g"), "file"),
          T("run-file", "Compiler et exécuter ce fichier seul", "c++ -std=c++20 -Wall -I. -Iinclude ${file} -o /tmp/${fileStem} && /tmp/${fileStem}", "file"),
          T("strict", "Vérifier (avertissements stricts)", "c++ -std=c++20 -Wall -Wextra -Wpedantic -fsyntax-only ${file}", "file"),
          T("debug", "Déboguer (gdb)", "c++ -std=c++20 -g -O0 ${file} -o /tmp/${fileStem} && gdb -q /tmp/${fileStem}", "file")],
         detect=["CMakeLists.txt"]),
    lang("csharp", "C#", ["cs", "csx"], "csharp", "//", C, "csharp-ls", "dotnet tool install -g csharp-ls", [], ["dotnet10-sdk"],
         [T("run", "dotnet run", "dotnet run"), T("build", "dotnet build", "dotnet build")], detect=["*.csproj"]),
    lang("dart", "Dart", ["dart"], "dart", "//", C, "dart", None, ["language-server", "--protocol=lsp"], [],
         [T("run", "dart run (distant)", "dart run ${file}", "file", target="remote"), T("test", "dart test", "dart test"),
          T("analyze", "dart analyze", "dart analyze")]),
    lang("php", "PHP", ["php", "phtml"], "php", "//", C, "intelephense", "npm i -g intelephense", ["--stdio"],
         PHP_PACKAGES,
         [T("run", "Exécuter (CLI)", "php ${file}", "file"),
          T("page", "Ouvrir la page dans l'aperçu", PHP_PAGE, "file", background=True),
          T("serve", "Serveur PHP (public/ ou racine)", PHP_SERVE, background=True),
          T("lint", "Vérifier la syntaxe (php -l)", "php -l ${file}", "file"),
          T("lint-all", "Vérifier la syntaxe du projet", "find . -name '*.php' -not -path './vendor/*' -print0 | xargs -0 -n1 php -l | grep -v '^No syntax errors'; true"),
          T("debug", "Déboguer avec Xdebug (port 9003)",
            "apk info -e php85-pecl-xdebug >/dev/null || apk add --no-cache php85-pecl-xdebug; "
            "php -d zend_extension=xdebug -d xdebug.mode=debug -d xdebug.start_with_request=yes ${file}", "file"),
          T("info", "Version et extensions", "php -v && php -m")],
         detect=["composer.json", "index.php", "public/index.php"]),
    lang("ruby", "Ruby", ["rb", "rake", "gemspec"], "ruby", "#", ("=begin", "=end"), "solargraph", "gem install solargraph", ["stdio"],
         ["ruby", "ruby-dev"], [T("run", "Exécuter", "ruby ${file}", "file"), T("bundle", "bundle install", "bundle install")],
         filenames=["Gemfile", "Rakefile"], detect=["Gemfile"]),
    lang("swift", "Swift", ["swift"], "swift", "//", C, "sourcekit-lsp", None, [], [],
         [T("build", "swift build (distant)", "swift build", target="remote")], detect=["Package.swift"]),
    lang("html", "HTML", ["html", "htm", "xhtml"], "xml", None, ("<!--", "-->"), "vscode-html-language-server",
         "npm i -g vscode-langservers-extracted", ["--stdio"], ["nodejs", "npm"],
         [T("live", "Aperçu instantané", "mobcode:serve"),
          T("preview", "Aperçu (serveur statique)", "npx --yes serve -l 5000 .", background=True)], detect=["index.html"]),
    lang("css", "CSS", ["css"], "css", None, C, "vscode-css-language-server", "npm i -g vscode-langservers-extracted", ["--stdio"]),
    lang("scss", "SCSS / Sass", ["scss", "sass", "less"], "scss", "//", C, "vscode-css-language-server",
         "npm i -g vscode-langservers-extracted", ["--stdio"]),
    lang("json", "JSON", ["json", "jsonc", "json5"], "json", None, None, "vscode-json-language-server",
         "npm i -g vscode-langservers-extracted", ["--stdio"]),
    lang("yaml", "YAML", ["yaml", "yml"], "yaml", "#", None, "yaml-language-server", "npm i -g yaml-language-server", ["--stdio"]),
    lang("toml", "TOML", ["toml"], "ini", "#", None, "taplo", "apk add taplo", ["lsp", "stdio"]),
    lang("xml", "XML", ["xml", "xsd", "svg", "plist"], "xml", None, ("<!--", "-->"), "lemminx", None, []),
    lang("markdown", "Markdown", ["md", "markdown", "mdx"], "markdown", None, ("<!--", "-->"), "marksman", None, ["server"]),
    lang("shell", "Shell", ["sh", "bash", "zsh"], "bash", "#", None, "bash-language-server", "npm i -g bash-language-server", ["start"],
         ["bash"], [T("run", "Exécuter", "sh ${file}", "file")], filenames=[".bashrc", ".zshrc", ".profile"]),
    lang("sql", "SQL", ["sql"], "sql", "--", C, "sqls", "go install github.com/sqls-server/sqls@latest", [], ["sqlite"],
         [T("sqlite", "Exécuter dans SQLite", "sqlite3 dev.db < ${file}", "file")]),
    lang("dockerfile", "Dockerfile", ["dockerfile"], "dockerfile", "#", None, "docker-langserver",
         "npm i -g dockerfile-language-server-nodejs", ["--stdio"], filenames=["Dockerfile", "Containerfile"]),
    lang("lua", "Lua", ["lua"], "lua", "--", ("--[[", "]]"), "lua-language-server", "apk add lua-language-server", [], ["lua5.4"],
         [T("run", "Exécuter", "lua5.4 ${file}", "file")]),
    lang("elixir", "Elixir", ["ex", "exs", "heex"], "elixir", "#", None, "elixir-ls", None, [], ["elixir"],
         [T("run", "Exécuter", "elixir ${file}", "file"), T("test", "mix test", "mix test")], filenames=["mix.exs"], detect=["mix.exs"]),
    lang("haskell", "Haskell", ["hs", "lhs"], "haskell", "--", ("{-", "-}"), "haskell-language-server-wrapper", None, ["--lsp"], ["ghc", "cabal"],
         [T("run", "runghc", "runghc ${file}", "file")], detect=["stack.yaml"]),
    lang("scala", "Scala", ["scala", "sc", "sbt"], "scala", "//", C, "metals", None, [], ["openjdk21"],
         [T("compile", "sbt compile (distant)", "sbt compile", target="remote")], detect=["build.sbt"]),
    lang("r", "R", ["r", "R", "rmd"], "r", "#", None, "R", None, ["--slave", "-e", "languageserver::run()"], ["R"],
         [T("run", "Rscript", "Rscript ${file}", "file")]),
    lang("zig", "Zig", ["zig", "zon"], "rust", "//", None, "zls", "apk add zls", [], ["zig"],
         [T("run", "zig run", "zig run ${file}", "file"), T("build", "zig build", "zig build")], detect=["build.zig"]),
    lang("makefile", "Makefile", ["mk", "mak"], "makefile", "#", None, None, filenames=["Makefile", "makefile", "GNUmakefile"]),
    lang("graphql", "GraphQL", ["graphql", "gql"], "graphql", "#", None, "graphql-lsp", "npm i -g graphql-language-service-cli", ["server", "-m", "stream"]),
    lang("terraform", "Terraform / HCL", ["tf", "tfvars", "hcl"], "ini", "#", C, "terraform-ls", None, ["serve"], [],
         [T("plan", "terraform plan", "terraform init && terraform plan", target="remote")]),
    lang("vue-sfc", "Vue SFC", ["vue"], "xml", None, ("<!--", "-->"), "vue-language-server", "npm i -g @vue/language-server", ["--stdio"]),
    lang("svelte-sfc", "Svelte", ["svelte"], "xml", None, ("<!--", "-->"), "svelteserver", "npm i -g svelte-language-server", ["--stdio"]),
]

NPM_DEV = lambda port: T("dev", "Serveur de dev", f"npm run dev -- --host 0.0.0.0 --port {port}", background=True)
FRAMEWORKS = [
    fw("flutter", "Flutter", ["dart"], ["pubspec.yaml"], [
        T("pub-get", "flutter pub get", "flutter pub get", target="remote"),
        T("analyze", "flutter analyze", "flutter analyze", target="remote"),
        T("test", "flutter test", "flutter test", target="remote"),
        T("run-web", "Lancer en web (aperçu)", "flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8080", target="remote", background=True),
        T("build-apk", "Build APK", "flutter build apk --release", target="remote"),
        T("build-aab", "Build App Bundle (Play)", "flutter build appbundle --release", target="remote"),
        T("build-web", "Build web", "flutter build web --release", target="remote")], contains="flutter",
       desc="Flutter s'exécute sur un hôte SSH (pas de SDK pour Linux musl) : l'APK revient s'installer sur le téléphone."),
    fw("android-gradle", "Android (Gradle)", ["kotlin", "java"], ["settings.gradle", "settings.gradle.kts"], [
        T("assemble", "assembleDebug (distant)", "./gradlew assembleDebug", target="remote"),
        T("bundle", "bundleRelease (distant)", "./gradlew bundleRelease", target="remote"),
        T("test", "Tests unitaires (distant)", "./gradlew test", target="remote")]),
    fw("react", "React (Vite)", ["javascript", "typescript"], ["package.json"], [
        NPM_DEV(5173), T("build", "npm run build", "npm run build")], contains='"react"'),
    fw("react-native", "React Native / Expo", ["javascript", "typescript"], ["app.json", "package.json"], [
        T("start", "expo start (tunnel)", "npx expo start --tunnel", background=True),
        T("eas-build", "EAS build Android", "npx eas-cli build -p android --non-interactive", target="remote")], contains='"expo"'),
    fw("nextjs", "Next.js", ["javascript", "typescript"], ["package.json"], [
        T("dev", "next dev", "npx next dev -H 0.0.0.0 -p 3000", background=True),
        T("build", "next build", "npx next build")], contains='"next"'),
    fw("vue", "Vue.js", ["javascript", "typescript", "vue-sfc"], ["package.json"], [NPM_DEV(5173), T("build", "npm run build", "npm run build")], contains='"vue"'),
    fw("nuxt", "Nuxt", ["javascript", "typescript", "vue-sfc"], ["nuxt.config.ts", "nuxt.config.js"], [
        T("dev", "nuxt dev", "npx nuxi dev --host 0.0.0.0", background=True), T("build", "nuxt build", "npx nuxi build")]),
    fw("angular", "Angular", ["typescript"], ["angular.json"], [
        T("serve", "ng serve", "npx ng serve --host 0.0.0.0", background=True), T("build", "ng build", "npx ng build")]),
    fw("svelte", "SvelteKit", ["javascript", "typescript", "svelte-sfc"], ["svelte.config.js"], [NPM_DEV(5173), T("build", "npm run build", "npm run build")]),
    fw("express", "Node.js / Express", ["javascript", "typescript"], ["package.json"], [
        T("start", "npm start", "npm start", background=True)], contains='"express"'),
    fw("nestjs", "NestJS", ["typescript"], ["nest-cli.json"], [
        T("dev", "nest start --watch", "npx nest start --watch", background=True), T("build", "nest build", "npx nest build")]),
    fw("django", "Django", ["python"], ["manage.py"], [
        T("runserver", "runserver", "python3 manage.py runserver 0.0.0.0:8000", background=True),
        T("migrate", "migrate", "python3 manage.py migrate"),
        T("makemigrations", "makemigrations", "python3 manage.py makemigrations"),
        T("test", "Tests Django", "python3 manage.py test")]),
    fw("flask", "Flask", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("run", "flask run", "python3 -m flask run --host 0.0.0.0 --debug", background=True)], contains="lask"),
    fw("fastapi", "FastAPI", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("dev", "uvicorn --reload", "python3 -m uvicorn main:app --host 0.0.0.0 --reload", background=True)], contains="fastapi"),
    fw("spring-boot", "Spring Boot", ["java", "kotlin"], ["pom.xml", "build.gradle", "build.gradle.kts"], [
        T("run", "bootRun (distant)", "./gradlew bootRun || ./mvnw spring-boot:run", target="remote", background=True),
        T("test", "Tests (distant)", "./gradlew test || ./mvnw test", target="remote")], contains="spring"),
    fw("laravel", "Laravel", ["php"], ["artisan"], [
        T("serve", "artisan serve", "php artisan serve --host 0.0.0.0 --port ${PORT:-8000}", background=True),
        T("migrate", "artisan migrate", "php artisan migrate --force"),
        T("fresh", "migrate:fresh --seed", "php artisan migrate:fresh --seed --force"),
        T("test", "Tests (artisan test)", "php artisan test"),
        T("routes", "Routes", "php artisan route:list"),
        T("tinker", "Tinker (REPL)", "php artisan tinker"),
        T("make", "Générer (artisan make:…)", "php artisan make:${MAKE:-controller} ${NAME:?Définissez NAME, ex. NAME=PostController}"),
        T("vite", "Assets (npm run dev)", "npm run dev -- --host", background=True)]),
    fw("rails", "Ruby on Rails", ["ruby"], ["config/routes.rb"], [
        T("server", "rails server", "bin/rails server -b 0.0.0.0", background=True),
        T("migrate", "db:migrate", "bin/rails db:migrate")]),
    fw("dotnet", "ASP.NET Core", ["csharp"], ["Program.cs"], [
        T("watch", "dotnet watch", "dotnet watch run --urls http://0.0.0.0:5000", background=True)]),
    fw("cargo-workspace", "Cargo workspace", ["rust"], ["Cargo.toml"], [
        T("check", "cargo check --workspace", "cargo check --workspace"),
        T("clippy", "cargo clippy", "cargo clippy --workspace --all-targets")], contains="[workspace]"),
    fw("docker-compose", "Docker Compose", ["yaml", "dockerfile"], ["docker-compose.yml", "compose.yaml", "compose.yml"], [
        T("up", "compose up (distant)", "docker compose up -d --build", target="remote"),
        T("logs", "compose logs", "docker compose logs -f --tail 200", target="remote", background=True)]),
]

DEPLOYS = [
    dep("git", "Git", [
        T("status", "git status", "git status -sb"),
        T("commit-push", "Commit + push", "git add -A && git commit -m \"${MOBCODE_MESSAGE:-mobcode: update}\" ; git push"),
        T("pull", "git pull --rebase", "git pull --rebase")], ["git", "cmd:ssh"],
        "Versionnement et push vers GitHub/GitLab/Gitea (déclenche la CI)."),
    dep("ssh-rsync", "SSH / rsync", [
        T("sync", "Synchroniser vers le serveur", "rsync -az --delete --exclude .git ./ \"$DEPLOY_HOST:$DEPLOY_PATH\""),
        T("restart", "Redémarrer le service", "ssh \"$DEPLOY_HOST\" \"$DEPLOY_RESTART\"")], ["rsync", "cmd:ssh"],
        "Copie le projet sur un serveur. Variables DEPLOY_HOST, DEPLOY_PATH, DEPLOY_RESTART dans .mobcode/env."),
    dep("docker", "Docker (hôte distant)", [
        T("build-push", "Build + push image", "docker build -t \"$IMAGE\" . && docker push \"$IMAGE\"", target="remote"),
        T("run", "Déployer le conteneur", "ssh \"$DEPLOY_HOST\" \"docker pull $IMAGE && docker rm -f app; docker run -d --name app -p 80:${PORT:-8080} $IMAGE\"")],
        ["docker-cli", "cmd:ssh"], "Construit l'image sur l'hôte distant (Docker n'est pas disponible sur Android)."),
    dep("github-actions", "GitHub Actions", [
        T("run-workflow", "Lancer le workflow", "gh workflow run deploy.yml --ref \"$(git branch --show-current)\""),
        T("watch", "Suivre le run", "gh run watch", background=True)], ["github-cli"]),
    dep("vercel", "Vercel", [T("deploy", "vercel --prod", "npx --yes vercel deploy --prod")], ["nodejs", "npm"]),
    dep("netlify", "Netlify", [T("deploy", "netlify deploy --prod", "npx --yes netlify-cli deploy --prod")], ["nodejs", "npm"]),
    dep("firebase", "Firebase Hosting", [T("deploy", "firebase deploy", "npx --yes firebase-tools deploy")], ["nodejs", "npm"]),
    dep("cloudflare", "Cloudflare Pages / Workers", [T("deploy", "wrangler deploy", "npx --yes wrangler deploy")], ["nodejs", "npm"]),
    dep("fly", "Fly.io", [T("deploy", "fly deploy", "flyctl deploy --remote-only")], [],
        "Build distant chez Fly.io : rien à compiler sur le téléphone."),
    dep("render", "Render / Railway (git)", [T("deploy", "Push de déploiement", "git push origin HEAD")], ["git"]),
    dep("kubernetes", "Kubernetes", [
        T("apply", "kubectl apply", "kubectl apply -f k8s/", target="remote"),
        T("rollout", "Statut du rollout", "kubectl rollout status deploy/\"$APP\"", target="remote")], ["kubectl"]),
    dep("google-play", "Google Play (fastlane)", [
        T("internal", "Publier en test interne", "fastlane supply --aab build/app/outputs/bundle/release/app-release.aab --track internal", target="remote")],
        [], "Signature et upload sur la machine distante (le keystore ne doit jamais être sur le téléphone en clair)."),
]


# ---------------------------------------------------------------- extended catalog
# More languages and frameworks so every well-known domain is covered.
C2 = ("/*", "*/")
EXTRA_LANGS = [
    lang("julia", "Julia", ["jl"], "julia", "#", ("#=", "=#"), "julia", None,
         ["--startup-file=no", "-e", "using LanguageServer; runserver()"], [],
         [T("run", "Exécuter", "julia ${file}", "file")], detect=["Project.toml"]),
    lang("perl", "Perl", ["pl", "pm", "t"], "perl", "#", None, "perlnavigator", "npm i -g perlnavigator-server", ["--stdio"],
         ["perl"], [T("run", "Exécuter", "perl ${file}", "file")]),
    lang("clojure", "Clojure", ["clj", "cljs", "cljc", "edn"], "clojure", ";", None, "clojure-lsp", None, [],
         ["openjdk21", "clojure"], [T("run", "Exécuter", "clojure -M ${file}", "file")], detect=["deps.edn", "project.clj"]),
    lang("ocaml", "OCaml", ["ml", "mli"], "ocaml", None, ("(*", "*)"), "ocamllsp", "opam install ocaml-lsp-server", [],
         ["ocaml", "opam"], [T("run", "Exécuter", "ocaml ${file}", "file"), T("build", "dune build", "dune build")],
         detect=["dune-project"]),
    lang("fsharp", "F#", ["fs", "fsi", "fsx"], "fsharp", "//", ("(*", "*)"), "fsautocomplete", "dotnet tool install -g fsautocomplete", [],
         ["dotnet10-sdk"], [T("run", "dotnet fsi", "dotnet fsi ${file}", "file")], detect=["*.fsproj"]),
    lang("erlang", "Erlang", ["erl", "hrl"], "erlang", "%", None, "erlang_ls", None, [], ["erlang28", "rebar3"],
         [T("compile", "erlc", "erlc ${file}", "file")], detect=["rebar.config"]),
    lang("groovy", "Groovy", ["groovy", "gvy", "gradle"], "groovy", "//", C2, None, packages=["openjdk21"],
         filenames=["Jenkinsfile"]),
    lang("powershell", "PowerShell", ["ps1", "psm1", "psd1"], "powershell", "#", ("<#", "#>"), None, packages=["powershell"],
         tasks=[T("run", "Exécuter", "pwsh ${file}", "file")]),
    lang("solidity", "Solidity", ["sol"], "javascript", "//", C2, "nomicfoundation-solidity-language-server",
         "npm i -g @nomicfoundation/solidity-language-server", ["--stdio"], ["nodejs", "npm"]),
    lang("gdscript", "GDScript", ["gd"], "python", "#", None, "python3", inst("py3-pip", "true"),
         ["-c", GODOT_LSP_BRIDGE], ["python3", "py3-pip"],
         [T("lint", "gdlint (fichier)", "gdlint ${file}", "file"), T("format", "gdformat (fichier)", "gdformat ${file}", "file")]),
    lang("gdshader", "Godot Shader", ["gdshader", "gdshaderinc"], "glsl", "//", ("/*", "*/")),
    lang("godot-resource", "Godot Scenes & Resources", ["tscn", "tres", "godot", "import", "gdextension"], "ini", ";", None,
         filenames=["project.godot", "export_presets.cfg"]),
    lang("latex", "LaTeX", ["tex", "sty", "cls", "bib"], "latex", "%", None, "texlab", None, [],
         ["texlive"], [T("pdf", "Compiler en PDF", "pdflatex -interaction=nonstopmode ${file}", "file")]),
    lang("nix", "Nix", ["nix"], "nix", "#", C2, "nil", None, [], filenames=["flake.lock"]),
    lang("protobuf", "Protocol Buffers", ["proto"], "protobuf", "//", C2, "buf", "go install github.com/bufbuild/buf/cmd/buf@latest",
         ["beta", "lsp"], ["protobuf"], [T("gen", "protoc", "protoc --proto_path=. ${fileRelative}", "file")]),
    lang("prisma", "Prisma", ["prisma"], "graphql", "//", None, "prisma-language-server", "npm i -g @prisma/language-server",
         ["--stdio"], ["nodejs", "npm"]),
    lang("assembly", "Assembleur", ["asm", "s", "S"], "x86asm", ";", None, "asm-lsp", None, [], ["build-base"]),
    lang("arduino", "Arduino", ["ino"], "cpp", "//", C2, "clangd", inst("cmd:clangd", "sudo apt-get install -y clangd"), [], ["cmd:clangd"]),
    lang("http", "Requêtes HTTP (.http)", ["http", "rest"], "http", "#", None, None),
    lang("properties", "Properties / .env", ["properties", "env", "ini", "cfg", "conf"], "ini", "#", None, None,
         filenames=[".env", ".env.local", ".editorconfig"]),
]

EXTRA_FRAMEWORKS = [
    # Web
    fw("astro", "Astro", ["javascript", "typescript"], ["astro.config.mjs", "astro.config.ts"], [
        T("dev", "astro dev", "npx astro dev --host 0.0.0.0", background=True), T("build", "astro build", "npx astro build")]),
    fw("tailwind", "Tailwind CSS", ["css", "html"], ["tailwind.config.js", "tailwind.config.ts"], [
        T("watch", "Compiler en continu", "npx tailwindcss -i ./src/input.css -o ./dist/output.css --watch", background=True)]),
    fw("express-ts", "Hono / Fastify", ["typescript", "javascript"], ["package.json"], [
        T("dev", "npm run dev", "npm run dev", background=True)], contains='"fastify"'),
    # Mobile
    fw("capacitor", "Ionic / Capacitor", ["javascript", "typescript"], ["capacitor.config.ts", "capacitor.config.json"], [
        T("sync", "cap sync", "npx cap sync"),
        T("android", "Build Android (distant)", "npx cap build android", target="remote")]),
    fw("kmp", "Kotlin Multiplatform", ["kotlin"], ["settings.gradle.kts"], [
        T("android", "Android debug (distant)", "./gradlew :composeApp:assembleDebug", target="remote"),
        T("test", "Tests (distant)", "./gradlew allTests", target="remote")], contains="multiplatform"),
    fw("ios-swift", "iOS / Swift (distant)", ["swift"], ["Package.swift"], [
        T("build", "swift build (Mac distant)", "swift build", target="remote"),
        T("test", "swift test (Mac distant)", "swift test", target="remote")],
       desc="Compilation iOS sur un Mac distant via SSH (Apple impose macOS)."),
    # Desktop
    fw("electron", "Electron", ["javascript", "typescript"], ["package.json"], [
        T("make", "Packager (distant)", "npx electron-forge make", target="remote")], contains='"electron"'),
    fw("tauri", "Tauri", ["rust", "typescript"], ["src-tauri/"], [
        T("build", "tauri build (distant)", "npx tauri build", target="remote")]),
    # Backend
    fw("gin", "Go · Gin", ["go"], ["go.mod"], [T("run", "go run .", "go run .", background=True)], contains="gin-gonic"),
    fw("axum", "Rust · Axum / Actix", ["rust"], ["Cargo.toml"], [
        T("run", "cargo run", "cargo run", background=True), T("watch", "cargo watch", "cargo watch -x run", background=True)],
       contains="axum"),
    fw("phoenix", "Elixir · Phoenix", ["elixir"], ["mix.exs"], [
        T("server", "phx.server", "mix phx.server", background=True), T("deps", "deps.get", "mix deps.get")], contains="phoenix"),
    fw("symfony", "Symfony", ["php"], ["composer.json"], [
        T("serve", "Serveur PHP", "php -S 0.0.0.0:${PORT:-8000} -t public", background=True),
        T("console", "bin/console (liste)", "php bin/console list"),
        T("cache", "Vider le cache", "php bin/console cache:clear"),
        T("test", "Tests", "php bin/phpunit")], contains="symfony"),
    fw("ktor", "Ktor", ["kotlin"], ["build.gradle.kts"], [T("run", "run (distant)", "./gradlew run", target="remote", background=True)],
       contains="io.ktor"),
    # Data & AI
    fw("jupyter", "Jupyter", ["python"], ["*.ipynb"], [
        T("lab", "JupyterLab", "python3 -m jupyter lab --ip 0.0.0.0 --no-browser --allow-root", background=True),
        T("execute", "Exécuter les notebooks", "python3 -m jupyter nbconvert --to notebook --execute --inplace *.ipynb")],
       packages=["py3-pip"]),
    fw("streamlit", "Streamlit", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("run", "streamlit run", "python3 -m streamlit run ${file} --server.address 0.0.0.0", scope="file", background=True)],
       contains="streamlit"),
    fw("ml-python", "PyTorch / TensorFlow", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("train", "Entraîner (distant)", "python3 train.py", target="remote")], contains="torch"),
    # DevOps
    fw("ansible", "Ansible", ["yaml"], ["ansible.cfg", "playbook.yml", "site.yml"], [
        T("check", "Simulation (--check)", "ansible-playbook site.yml --check"),
        T("apply", "Appliquer", "ansible-playbook site.yml")], packages=["ansible"]),
    fw("helm", "Helm", ["yaml"], ["Chart.yaml"], [
        T("lint", "helm lint", "helm lint ."), T("template", "helm template", "helm template .")], packages=["helm"]),
    fw("gh-actions", "GitHub Actions", ["yaml"], [".github/workflows/"], [
        T("lint", "actionlint", "actionlint")], packages=["actionlint"]),
    # Systems / embedded
    fw("platformio", "PlatformIO (embarqué)", ["cpp", "c", "arduino"], ["platformio.ini"], [
        T("build", "pio run", "pio run"), T("upload", "Téléverser (distant)", "pio run -t upload", target="remote")],
       packages=["py3-pip"]),
    # Game
    fw("godot", "Godot 4", ["gdscript", "gdshader", "godot-resource"], ["project.godot"], [
        T("lint", "Analyser les scripts (gdlint)", "gdlint ."),
        T("format", "Formater les scripts (gdformat)", "gdformat ."),
        T("check", "Vérifier le projet (Godot headless)", "${GODOT:-godot} --headless --path . --import --quit", target="remote"),
        T("test", "Tests GUT", "${GODOT:-godot} --headless --path . -s addons/gut/gut_cmdln.gd -gexit", target="remote"),
        T("export-web", "Exporter pour le web", "mkdir -p build/web && ${GODOT:-godot} --headless --path . --export-release Web build/web/index.html", target="remote"),
        T("serve-web", "Jouer dans l'aperçu web", "python3 -m http.server 8060 --bind 0.0.0.0 -d build/web", target="remote", background=True),
        T("export-android", "Exporter APK Android", "mkdir -p build && ${GODOT:-godot} --headless --path . --export-release Android build/game.apk", target="remote"),
        T("export-linux", "Exporter Linux", "mkdir -p build/linux && ${GODOT:-godot} --headless --path . --export-release Linux build/linux/game.x86_64", target="remote"),
        T("templates", "Installer les modèles d'export",
          "V=$(${GODOT:-godot} --version | sed -E 's/^([0-9]+\\.[0-9]+(\\.[0-9]+)?)\\.([a-z]+[0-9]*).*/\\1-\\3/'); "
          "D=~/.local/share/godot/export_templates/$(${GODOT:-godot} --version | sed -E 's/^([0-9.]+\\.[a-z]+[0-9]*).*/\\1/'); "
          "mkdir -p \"$D\" && curl -fL \"https://github.com/godotengine/godot/releases/download/$V/Godot_v${V}_export_templates.tpz\" -o /tmp/t.tpz "
          "&& unzip -o -j /tmp/t.tpz 'templates/*' -d \"$D\" && rm /tmp/t.tpz", target="remote")],
       packages=["python3", "py3-pip"],
       desc="Jeux 2D/3D avec Godot 4 : GDScript, shaders, scènes. Édition, lint et format sur le téléphone ; "
            "import, tests GUT et exports (Web jouable dans l'aperçu, APK Android) sur l'hôte où Godot est installé."),
    fw("love2d", "LÖVE (Lua)", ["lua"], ["conf.lua"], [
        T("zip", "Empaqueter .love", "zip -9 -r game.love . -x '.git/*'")]),
    # Database
    fw("prisma-orm", "Prisma ORM", ["prisma", "typescript"], ["prisma/"], [
        T("generate", "prisma generate", "npx prisma generate"),
        T("migrate", "prisma migrate dev", "npx prisma migrate dev")]),
    # Docs
    fw("mkdocs", "MkDocs", ["markdown"], ["mkdocs.yml"], [
        T("serve", "mkdocs serve", "python3 -m mkdocs serve -a 0.0.0.0:8000", background=True),
        T("build", "mkdocs build", "python3 -m mkdocs build")], packages=["mkdocs", "mkdocs-material", "py3-regex"]),
    fw("docusaurus", "Docusaurus", ["javascript", "markdown"], ["package.json"], [
        T("start", "docusaurus start", "npx docusaurus start --host 0.0.0.0", background=True)], contains="@docusaurus"),
    # Blockchain
    fw("hardhat", "Hardhat", ["solidity", "javascript"], ["hardhat.config.js", "hardhat.config.ts"], [
        T("compile", "compile", "npx hardhat compile"), T("test", "test", "npx hardhat test"),
        T("node", "Nœud local", "npx hardhat node --hostname 0.0.0.0", background=True)]),
    fw("foundry", "Foundry", ["solidity"], ["foundry.toml"], [
        T("build", "forge build", "forge build"), T("test", "forge test", "forge test")]),
]

# Domains + human descriptions for the store. Plugins not listed default to
# their kind ("general" for languages).
META = {
    "python": (["general", "backend", "data", "scripting"], "Langage polyvalent : scripts, web, data science, IA."),
    "javascript": (["web", "backend"], "Le langage du web, côté navigateur et serveur (Node.js)."),
    "typescript": (["web", "backend"], "JavaScript typé pour les grandes bases de code."),
    "rust": (["systems", "backend", "general"], "Sûreté mémoire et performances natives."),
    "go": (["backend", "devops", "systems"], "Services réseau et outils cloud rapides à compiler."),
    "java": (["backend", "mobile", "general"], "Plateforme d'entreprise et Android."),
    "kotlin": (["mobile", "backend"], "Langage moderne d'Android et du backend JVM."),
    "c": (["systems"], "Programmation système et embarquée."),
    "cpp": (["systems", "game"], "Performances maximales : moteurs, systèmes, jeux."),
    "csharp": (["backend", "game", "desktop"], ".NET : web, desktop et jeux (Unity)."),
    "dart": (["mobile", "web"], "Le langage de Flutter."),
    "php": (["web", "backend"], "Applications web côté serveur."),
    "ruby": (["web", "backend", "scripting"], "Productivité et Ruby on Rails."),
    "swift": (["mobile"], "Applications Apple (compilation sur un Mac distant)."),
    "html": (["web"], "Structure des pages web."),
    "css": (["web"], "Mise en forme des pages web."),
    "scss": (["web"], "CSS avec variables, imbrication et mixins."),
    "json": (["general"], "Données et configuration."),
    "yaml": (["devops"], "Configuration (CI, Kubernetes, Compose…)."),
    "toml": (["general"], "Configuration lisible (Cargo, pyproject…)."),
    "xml": (["general"], "Documents et configuration XML."),
    "markdown": (["docs"], "Documentation et notes."),
    "shell": (["scripting", "devops"], "Scripts shell et automatisation."),
    "sql": (["database"], "Requêtes et schémas de bases de données."),
    "dockerfile": (["devops"], "Images de conteneurs."),
    "lua": (["scripting", "game"], "Script embarqué (jeux, Neovim, Roblox…)."),
    "elixir": (["backend"], "Systèmes concurrents et tolérants aux pannes (BEAM)."),
    "haskell": (["general"], "Programmation fonctionnelle pure."),
    "scala": (["backend", "data"], "JVM fonctionnelle (Spark, Akka)."),
    "r": (["data"], "Statistiques et analyse de données."),
    "zig": (["systems"], "Programmation système simple et explicite."),
    "makefile": (["systems", "scripting"], "Automatisation de builds."),
    "graphql": (["web", "backend"], "Schémas et requêtes d'API."),
    "terraform": (["devops"], "Infrastructure as Code."),
    "vue-sfc": (["web"], "Composants Vue monofichier."),
    "svelte-sfc": (["web"], "Composants Svelte."),
    "julia": (["data"], "Calcul scientifique haute performance."),
    "perl": (["scripting"], "Traitement de texte et scripts système."),
    "clojure": (["general", "backend"], "Lisp moderne sur la JVM."),
    "ocaml": (["general"], "Fonctionnel typé et rapide."),
    "fsharp": (["general", "data"], "Fonctionnel sur .NET."),
    "erlang": (["backend"], "Télécoms et systèmes distribués."),
    "groovy": (["devops", "scripting"], "Scripts Gradle et Jenkins."),
    "powershell": (["scripting", "devops"], "Automatisation Windows et multiplateforme."),
    "solidity": (["blockchain"], "Smart contracts Ethereum."),
    "gdscript": (["game"], "Scripts du moteur Godot."),
    "latex": (["docs"], "Documents scientifiques et PDF."),
    "nix": (["devops"], "Environnements reproductibles."),
    "protobuf": (["backend"], "Schémas gRPC et sérialisation."),
    "prisma": (["database"], "Schémas Prisma ORM."),
    "assembly": (["systems"], "Code machine lisible."),
    "arduino": (["embedded", "systems"], "Microcontrôleurs Arduino."),
    "http": (["web", "backend"], "Tester des API REST depuis l'éditeur : requêtes, variables, réponse formatée (format REST Client / JetBrains)."),
    "properties": (["general"], "Fichiers .env, .ini et properties."),
    # Frameworks
    "flutter": (["mobile", "web", "desktop"], "Apps mobiles, web et desktop depuis un seul code Dart."),
    "android-gradle": (["mobile"], "Apps Android natives (build sur l'hôte)."),
    "react": (["web"], "Interfaces web avec React et Vite."),
    "react-native": (["mobile"], "Apps mobiles React Native / Expo."),
    "nextjs": (["web", "backend"], "React full-stack avec rendu serveur."),
    "vue": (["web"], "Framework web progressif."),
    "nuxt": (["web", "backend"], "Vue full-stack."),
    "angular": (["web"], "Framework web d'entreprise."),
    "svelte": (["web"], "Apps web compilées SvelteKit."),
    "express": (["backend"], "API et serveurs Node.js."),
    "nestjs": (["backend"], "Backend Node.js structuré."),
    "django": (["backend", "web"], "Framework web Python « batteries included »."),
    "flask": (["backend", "web"], "Micro-framework web Python."),
    "fastapi": (["backend"], "API Python rapides et typées."),
    "spring-boot": (["backend"], "Applications Java/Kotlin d'entreprise."),
    "laravel": (["backend", "web"], "Framework PHP élégant."),
    "rails": (["backend", "web"], "Ruby on Rails."),
    "dotnet": (["backend", "web"], "ASP.NET Core."),
    "cargo-workspace": (["systems"], "Espaces de travail Cargo multi-crates."),
    "docker-compose": (["devops"], "Applications multi-conteneurs."),
    "astro": (["web"], "Sites web rapides orientés contenu."),
    "tailwind": (["web"], "CSS utilitaire."),
    "express-ts": (["backend"], "Serveurs Node.js modernes."),
    "capacitor": (["mobile", "web"], "Apps mobiles hybrides à partir du web."),
    "kmp": (["mobile"], "Code Kotlin partagé Android/iOS/desktop."),
    "ios-swift": (["mobile"], None),
    "electron": (["desktop"], "Apps desktop en technologies web."),
    "tauri": (["desktop"], "Apps desktop légères Rust + web."),
    "gin": (["backend"], "Framework web Go."),
    "axum": (["backend"], "Serveurs web Rust."),
    "phoenix": (["backend", "web"], "Web temps réel en Elixir."),
    "symfony": (["backend", "web"], "Framework PHP professionnel."),
    "ktor": (["backend"], "Serveurs Kotlin asynchrones."),
    "jupyter": (["data", "ai"], "Notebooks interactifs."),
    "streamlit": (["data", "web"], "Apps data en Python pur."),
    "ml-python": (["data", "ai"], "Deep learning (entraînement sur GPU distant)."),
    "ansible": (["devops"], "Automatisation de configuration."),
    "helm": (["devops"], "Paquets Kubernetes."),
    "gh-actions": (["devops"], "Workflows CI/CD GitHub."),
    "platformio": (["embedded", "systems"], "Firmware pour microcontrôleurs."),
    "godot": (["game"], "Moteur de jeu libre 2D/3D."),
    "love2d": (["game"], "Jeux 2D en Lua."),
    "prisma-orm": (["database", "backend"], "ORM TypeScript typé."),
    "mkdocs": (["docs"], "Sites de documentation."),
    "docusaurus": (["docs", "web"], "Sites de documentation React."),
    "hardhat": (["blockchain"], "Environnement Ethereum JavaScript."),
    "foundry": (["blockchain"], "Toolkit Ethereum en Solidity."),
}

# ---------------------------------------------------------------- preparation
# Ready-checks run before a task; when one fails its `run` goes first. Each
# check is cheap (file tests) so it can run before every task.
NODE_DEPS = P(
    "Installer les dépendances (node_modules)",
    "[ ! -f package.json ] || { [ -d node_modules ] && [ ! package.json -nt node_modules ]; }",
    "if [ -f pnpm-lock.yaml ]; then npx --yes pnpm install; elif [ -f yarn.lock ]; then npx --yes yarn install; "
    "elif [ -f bun.lockb ] || [ -f bun.lock ]; then npx --yes bun install; else npm install; fi && touch node_modules",
)
PY_DEPS = P(
    "Créer l'environnement Python (.venv) et installer requirements.txt",
    "[ ! -f requirements.txt ] || [ .venv/.mobcode-deps -nt requirements.txt ]",
    "{ [ -x .venv/bin/python ] || python3 -m venv .venv; } && .venv/bin/python -m pip install -r requirements.txt "
    "&& touch .venv/.mobcode-deps",
)
PREPARE = {
    "javascript": [NODE_DEPS],
    "typescript": [NODE_DEPS],
    "python": [PY_DEPS],
    "php": [P("composer install", "[ ! -f composer.json ] || [ vendor/autoload.php -nt composer.json ]",
              "composer install --no-interaction --prefer-dist && touch vendor/autoload.php")],
    "ruby": [P("bundle install", "[ ! -f Gemfile ] || bundle check >/dev/null 2>&1", "bundle install")],
    "elixir": [P("mix deps.get", "[ ! -f mix.exs ] || [ -d deps ]", "mix deps.get")],
    "dart": [P("pub get", "[ ! -f pubspec.yaml ] || [ .dart_tool/package_config.json -nt pubspec.yaml ]",
               "flutter pub get 2>/dev/null || dart pub get")],
    "godot": [P("Installer gdtoolkit (gdlint, gdformat)", "command -v gdlint >/dev/null",
                "python3 -m pip install --user 'gdtoolkit==4.*'")],
}

# ---------------------------------------------------------------- tools
def tool(id, name, extends, detect, tasks, contains=None, packages=(), prepare=(), cats=("tooling",), desc=""):
    m = {"id": id, "name": name, "kind": "tool", "version": "1.0.0", "description": desc,
         "extends": list(extends), "detect": list(detect), "packages": list(packages),
         "tasks": list(tasks), "categories": list(cats)}
    if contains: m["detect_contains"] = contains
    if prepare: m["prepare"] = list(prepare)
    return m

CMAKE_CONF = "cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON && ln -sf build/compile_commands.json compile_commands.json"
TOOLS = [
    # ---- C / C++
    tool("cmake", "CMake", ["c", "cpp"], ["CMakeLists.txt"], [
        T("configure", "Configurer (Debug, compile_commands)", CMAKE_CONF),
        T("build", "Compiler", "cmake --build build -j\"$(nproc)\""),
        T("test", "Tests (CTest)", "ctest --test-dir build --output-on-failure -j\"$(nproc)\""),
        T("release", "Build Release", "cmake -S . -B build-release -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build-release -j\"$(nproc)\""),
        T("clean", "Nettoyer", "rm -rf build build-release")],
        packages=["cmake", "samurai", "build-base"],
        prepare=[P("Configurer CMake (compile_commands.json pour clangd)", "[ -f build/compile_commands.json ]", CMAKE_CONF)],
        cats=("tooling", "systems"),
        desc="Projets C/C++ CMake : configuration Ninja, build parallèle, CTest, et compile_commands.json pour l'intelligence de code sur tout le projet."),
    tool("meson", "Meson", ["c", "cpp"], ["meson.build"], [
        T("setup", "meson setup", "meson setup build"), T("compile", "Compiler", "meson compile -C build"),
        T("test", "Tests", "meson test -C build")],
        packages=["meson", "samurai", "build-base"],
        prepare=[P("meson setup", "[ -d build ]", "meson setup build")], cats=("tooling", "systems"),
        desc="Build Meson + Ninja (GNOME, systemd, Mesa…)."),
    tool("make", "Make", ["c", "cpp", "makefile"], ["Makefile", "makefile", "GNUmakefile"], [
        T("build", "make", "make -j\"$(nproc)\""), T("test", "make test", "make test"), T("clean", "make clean", "make clean"),
        T("compdb", "Générer compile_commands.json (bear)", "make clean && bear -- make -j\"$(nproc)\"")],
        packages=["build-base", "bear"], cats=("tooling", "systems"),
        desc="Projets Make : build parallèle et compile_commands.json via bear pour clangd."),
    tool("cpp-quality", "Analyse C/C++ (cppcheck, clang-tidy, Valgrind)", ["c", "cpp"], ["CMakeLists.txt", "Makefile", "meson.build"], [
        T("cppcheck", "cppcheck", "cppcheck --enable=warning,performance,portability --inline-suppr --quiet ."),
        T("tidy", "clang-tidy (fichier)", "clang-tidy -p . ${file}", "file"),
        T("format", "clang-format (fichier)", "clang-format -i ${file}", "file"),
        T("valgrind", "Valgrind (exécutable)", "valgrind --leak-check=full ./build/$(basename \"$PWD\")")],
        packages=["cppcheck", "cmd:clang-tidy", "valgrind", "gdb"], cats=("tooling", "systems"),
        desc="Analyse statique, formatage et détection de fuites mémoire."),
    tool("conan", "Conan", ["cpp"], ["conanfile.txt", "conanfile.py"], [
        T("install", "conan install", "conan install . --output-folder=build --build=missing")],
        packages=["py3-pip"], prepare=[P("Installer Conan", "command -v conan >/dev/null", "python3 -m pip install --user conan")],
        cats=("tooling", "systems"), desc="Gestionnaire de paquets C/C++."),
    tool("vcpkg", "vcpkg", ["cpp"], ["vcpkg.json"], [
        T("install", "vcpkg install (distant)", "vcpkg install", target="remote")], cats=("tooling", "systems"),
        desc="Dépendances C/C++ Microsoft (exécuté sur l'hôte)."),
    tool("bazel", "Bazel", ["cpp", "java", "go", "python"], ["MODULE.bazel", "WORKSPACE", "WORKSPACE.bazel"], [
        T("build", "bazel build //...", "bazel build //...", target="remote"),
        T("test", "bazel test //...", "bazel test //...", target="remote")], cats=("tooling",),
        desc="Monorepos multi-langages à grande échelle (exécuté sur l'hôte)."),
    # ---- Java / JVM
    tool("maven", "Maven", ["java", "kotlin"], ["pom.xml"], [
        T("compile", "Compiler", "mvn -q -T1C compile"), T("test", "Tests", "mvn -T1C test"),
        T("package", "Packager", "mvn -T1C -DskipTests package"), T("deps", "Arbre des dépendances", "mvn dependency:tree"),
        T("verify", "Vérification complète", "mvn -T1C verify")],
        packages=["maven", "openjdk21"], cats=("tooling", "backend"),
        desc="Projets Java/Kotlin Maven, y compris multi-modules (build parallèle -T1C)."),
    tool("gradle", "Gradle", ["java", "kotlin", "groovy"], ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], [
        T("build", "Build", "if [ -x ./gradlew ]; then ./gradlew build; else gradle build; fi"),
        T("test", "Tests", "if [ -x ./gradlew ]; then ./gradlew test; else gradle test; fi"),
        T("tasks", "Lister les tâches", "if [ -x ./gradlew ]; then ./gradlew tasks; else gradle tasks; fi"),
        T("deps", "Dépendances", "if [ -x ./gradlew ]; then ./gradlew dependencies; else gradle dependencies; fi")],
        packages=["gradle", "openjdk21"], cats=("tooling", "backend"),
        desc="Projets Gradle (Java, Kotlin, Groovy), wrapper du projet utilisé en priorité."),
    # ---- Python
    tool("poetry", "Poetry", ["python"], ["poetry.lock", "pyproject.toml"], [
        T("install", "poetry install", "poetry install"), T("test", "Tests", "poetry run pytest"),
        T("run", "Exécuter le fichier", "poetry run python ${file}", "file"), T("build", "poetry build", "poetry build")],
        contains="tool.poetry", packages=["poetry"], cats=("tooling",),
        prepare=[P("poetry install", "[ -d .venv ] && [ ! poetry.lock -nt .venv ]",
                   "poetry config virtualenvs.in-project true && poetry install && touch .venv")],
        desc="Dépendances et packaging Python avec Poetry."),
    tool("uv", "uv", ["python"], ["uv.lock"], [
        T("sync", "uv sync", "uv sync"), T("run", "Exécuter le fichier", "uv run ${file}", "file"),
        T("test", "Tests", "uv run pytest")],
        packages=["uv"], prepare=[P("uv sync", "[ -d .venv ] && [ ! uv.lock -nt .venv ]", "uv sync")], cats=("tooling",),
        desc="Gestionnaire Python ultra-rapide (Astral)."),
    tool("pytest", "pytest", ["python"], ["pytest.ini", "conftest.py", "tests/"], [
        T("test", "Tous les tests", "python3 -m pytest -q"),
        T("file", "Tests du fichier", "python3 -m pytest -q ${file}", "file"),
        T("cov", "Couverture", "python3 -m pytest --cov -q"),
        T("failed", "Relancer les échecs", "python3 -m pytest --lf -q")], cats=("tooling",),
        prepare=[P("Installer pytest", "python3 -m pytest --version >/dev/null 2>&1", "python3 -m pip install pytest pytest-cov")],
        desc="Tests Python : suite complète, fichier courant, couverture."),
    tool("ruff", "Ruff (lint & format Python)", ["python"], ["ruff.toml", ".ruff.toml", "pyproject.toml"], [
        T("check", "Lint", "ruff check ."), T("fix", "Corriger", "ruff check --fix ."),
        T("format", "Formater", "ruff format .")], packages=["ruff"], cats=("tooling",),
        desc="Linter et formateur Python très rapide (remplace flake8, isort, black)."),
    tool("mypy", "mypy", ["python"], ["mypy.ini", ".mypy.ini", "setup.cfg"], [
        T("check", "Vérifier les types", "python3 -m mypy .")], cats=("tooling",),
        prepare=[P("Installer mypy", "python3 -m mypy --version >/dev/null 2>&1", "python3 -m pip install mypy")],
        desc="Vérification statique des types Python."),
    tool("pre-commit", "pre-commit", [], [".pre-commit-config.yaml"], [
        T("run", "Lancer tous les hooks", "pre-commit run --all-files")], cats=("tooling",),
        prepare=[P("Installer pre-commit", "command -v pre-commit >/dev/null", "python3 -m pip install --user pre-commit")],
        desc="Hooks de qualité multi-langages avant chaque commit."),
    # ---- JavaScript / TypeScript
    tool("pnpm", "pnpm", ["javascript", "typescript"], ["pnpm-lock.yaml", "pnpm-workspace.yaml"], [
        T("install", "pnpm install", "npx --yes pnpm install"), T("build", "Build (tous les paquets)", "npx --yes pnpm -r build"),
        T("test", "Tests (tous les paquets)", "npx --yes pnpm -r test"), T("dev", "pnpm dev", "npx --yes pnpm dev", background=True)],
        packages=["nodejs", "npm"], cats=("tooling", "web"), desc="Gestionnaire de paquets efficace pour monorepos (workspaces)."),
    tool("yarn", "Yarn", ["javascript", "typescript"], ["yarn.lock"], [
        T("install", "yarn install", "npx --yes yarn install"), T("build", "yarn build", "npx --yes yarn build"),
        T("test", "yarn test", "npx --yes yarn test")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Gestionnaire de paquets Yarn (v1 et Berry)."),
    tool("nx", "Nx (monorepo)", ["javascript", "typescript"], ["nx.json"], [
        T("affected-build", "Build des projets impactés", "npx nx affected -t build"),
        T("affected-test", "Tests des projets impactés", "npx nx affected -t test"),
        T("all", "Build de tout le monorepo", "npx nx run-many -t build"),
        T("graph", "Graphe des projets", "npx nx graph --file=nx-graph.html")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Monorepos JS/TS à grande échelle : build incrémental et cache."),
    tool("turborepo", "Turborepo", ["javascript", "typescript"], ["turbo.json"], [
        T("build", "turbo build", "npx turbo run build"), T("test", "turbo test", "npx turbo run test"),
        T("dev", "turbo dev", "npx turbo run dev", background=True)], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Orchestrateur de monorepos avec cache incrémental."),
    tool("eslint", "ESLint", ["javascript", "typescript"], ["eslint.config.js", "eslint.config.mjs", "eslint.config.ts", ".eslintrc.json", ".eslintrc.js", ".eslintrc.cjs"], [
        T("lint", "Lint", "npx eslint ."), T("fix", "Corriger", "npx eslint . --fix"),
        T("file", "Lint du fichier", "npx eslint ${file}", "file")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Analyse statique JavaScript/TypeScript."),
    tool("prettier", "Prettier", ["javascript", "typescript", "css", "html", "json", "markdown"], [".prettierrc", ".prettierrc.json", "prettier.config.js", ".prettierrc.js", ".prettierrc.mjs"], [
        T("check", "Vérifier le format", "npx prettier --check ."), T("write", "Formater tout", "npx prettier --write ."),
        T("file", "Formater le fichier", "npx prettier --write ${file}", "file")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Formateur de code (JS, TS, CSS, HTML, JSON, Markdown)."),
    tool("jest", "Jest", ["javascript", "typescript"], ["jest.config.js", "jest.config.ts", "jest.config.mjs"], [
        T("test", "Tests", "npx jest"), T("file", "Tests du fichier", "npx jest ${file}", "file"),
        T("cov", "Couverture", "npx jest --coverage")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Tests JavaScript/TypeScript."),
    tool("vitest", "Vitest", ["javascript", "typescript"], ["vitest.config.ts", "vitest.config.js", "vitest.config.mts"], [
        T("test", "Tests", "npx vitest run"), T("watch", "Tests en continu", "npx vitest", background=True),
        T("cov", "Couverture", "npx vitest run --coverage")], packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Tests rapides pour Vite."),
    tool("playwright", "Playwright (tests E2E)", ["javascript", "typescript"], ["playwright.config.ts", "playwright.config.js"], [
        T("test", "Tests E2E (distant)", "npx playwright test", target="remote"),
        T("report", "Rapport HTML (aperçu)", "npx playwright show-report --host 0.0.0.0", target="remote", background=True)],
        cats=("tooling", "web"), desc="Tests de bout en bout dans de vrais navigateurs (sur l'hôte)."),
    tool("tsc-projects", "TypeScript (projets référencés)", ["typescript"], ["tsconfig.json"], [
        T("build", "tsc --build", "npx tsc --build"), T("watch", "tsc --build --watch", "npx tsc --build --watch", background=True)],
        contains="references", packages=["nodejs", "npm"], cats=("tooling", "web"),
        desc="Build incrémental des grands projets TypeScript (project references)."),
    # ---- Rust / Go
    tool("rust-quality", "Rust : clippy, fmt, doc, bench", ["rust"], ["Cargo.toml"], [
        T("clippy", "clippy (strict)", "cargo clippy --workspace --all-targets -- -D warnings"),
        T("fmt", "Vérifier le format", "cargo fmt --all -- --check"), T("fmt-fix", "Formater", "cargo fmt --all"),
        T("doc", "Documentation", "cargo doc --workspace --no-deps"), T("bench", "Benchmarks (distant)", "cargo bench", target="remote"),
        T("check", "cargo check (rapide)", "cargo check --workspace --all-targets")], packages=["rust", "cargo"], cats=("tooling", "systems"),
        desc="Qualité Rust sur tout le workspace."),
    tool("go-quality", "Go : vet, race, golangci-lint", ["go"], ["go.mod"], [
        T("vet", "go vet", "go vet ./..."), T("race", "Tests avec détecteur de courses", "go test -race ./..."),
        T("lint", "golangci-lint", "golangci-lint run ./..."), T("cover", "Couverture", "go test -cover ./..."),
        T("tidy", "go mod tidy", "go mod tidy")], packages=["go", "golangci-lint"], cats=("tooling", "backend"),
        desc="Qualité et tests Go sur tous les paquets."),
    # ---- .NET / PHP / Ruby
    tool("dotnet-sln", ".NET (solution)", ["csharp", "fsharp"], ["*.sln", "*.slnx"], [
        T("build", "dotnet build", "dotnet build"), T("test", "dotnet test", "dotnet test"),
        T("restore", "dotnet restore", "dotnet restore"), T("format", "dotnet format", "dotnet format")],
        packages=["dotnet10-sdk"], cats=("tooling", "backend"), desc="Solutions .NET multi-projets."),
    tool("composer", "Composer", ["php"], ["composer.json"], [
        T("install", "composer install", "composer install"), T("update", "composer update", "composer update"),
        T("dump", "Autoload", "composer dump-autoload -o"),
        T("require", "Ajouter un paquet", "composer require ${PKG:?Définissez PKG, ex. PKG=guzzlehttp/guzzle}"),
        T("audit", "Audit de sécurité", "composer audit"),
        T("laravel-new", "Nouveau projet Laravel (dossier laravel-app/)", "composer create-project laravel/laravel laravel-app")], packages=PHP_PACKAGES, cats=("tooling", "backend"),
        desc="Dépendances PHP."),
    tool("phpunit", "PHPUnit", ["php"], ["phpunit.xml", "phpunit.xml.dist"], [
        T("test", "Tests", "vendor/bin/phpunit --colors=always"), T("file", "Tests du fichier", "vendor/bin/phpunit --colors=always ${file}", "file")],
        cats=("tooling", "backend"), desc="Tests PHP."),
    tool("rspec", "RSpec / RuboCop", ["ruby"], [".rspec", "spec/"], [
        T("test", "rspec", "bundle exec rspec"), T("lint", "rubocop", "bundle exec rubocop")], packages=["ruby", "ruby-bundler"],
        cats=("tooling", "backend"), desc="Tests et lint Ruby."),
    # ---- generic task runners
    tool("just", "just", [], ["justfile", "Justfile", ".justfile"], [
        T("list", "Lister les recettes", "just --list"), T("default", "Recette par défaut", "just")], packages=["just"],
        cats=("tooling",), desc="Lanceur de commandes de projet (alternative moderne à make)."),
    tool("taskfile", "Task (Taskfile)", [], ["Taskfile.yml", "Taskfile.yaml"], [
        T("list", "Lister les tâches", "go-task --list || task --list"), T("default", "Tâche par défaut", "go-task || task")],
        packages=["go-task-task"], cats=("tooling",), desc="Lanceur de tâches YAML."),
    tool("melos", "Melos (monorepo Dart)", ["dart"], ["melos.yaml"], [
        T("bootstrap", "melos bootstrap", "melos bootstrap", target="remote"),
        T("test", "melos run test", "melos run test", target="remote")], cats=("tooling", "mobile"),
        desc="Monorepos Dart/Flutter."),
]

# ---------------------------------------------------------------- domain toolkits
# AI agents, reverse engineering & security, embedded, documentation, web /
# Python games, mobile and more deploy targets. Tools without `detect` are
# "on demand": the user activates them in the store (they then appear in Run
# for every project); a marker file (CLAUDE.md, *.ino…) activates them too.

def gh_latest(repo):
    """Shell snippet setting $v to the latest GitHub release tag of repo."""
    return (f"v=$(curl -fsSL https://api.github.com/repos/{repo}/releases/latest "
            "| sed -n 's/.*\"tag_name\": *\"\\([^\"]*\\)\".*/\\1/p') && [ -n \"$v\" ]")

def npm_global(check, pkgs, label):
    return P(label, f"command -v {check}", f"npm i -g {pkgs}")

PG_DATA = "/var/lib/mobcode/pg"
# Android has no SysV shared memory: PostgreSQL must use mmap.
def pg_ctl(action):
    return ("su postgres -c \"pg_ctl -D " + PG_DATA + " -l " + PG_DATA + "/server.log -w "
            "-o '-c listen_addresses=127.0.0.1 -c shared_memory_type=mmap -c dynamic_shared_memory_type=mmap' " + action + "\"")
PG_INIT = ("mkdir -p /run/postgresql " + PG_DATA + " && chown postgres /run/postgresql " + PG_DATA + " && "
           "{ [ -s " + PG_DATA + "/PG_VERSION ] || su postgres -c 'initdb -D " + PG_DATA + " -U postgres --auth=trust -E UTF8' >/dev/null; }")

AI_RUNTIME = ["nodejs", "npm", "libgcc", "libstdc++", "ripgrep", "git"]

DOMAIN_TOOLS = [
    # ---- AI agents (terminal agents: they read/edit the project, run commands)
    tool("claude-code", "Claude Code", [], ["CLAUDE.md", ".claude/"], [
        T("start", "Lancer Claude Code (agent)", "USE_BUILTIN_RIPGREP=0 claude"),
        T("continue", "Reprendre la dernière session", "USE_BUILTIN_RIPGREP=0 claude --continue"),
        T("review", "Revue du diff git", "USE_BUILTIN_RIPGREP=0 claude -p 'Fais une revue du diff git en cours : bugs, sécurité, lisibilité.'"),
        T("init", "Créer CLAUDE.md (mémoire du projet)", "USE_BUILTIN_RIPGREP=0 claude -p /init"),
        T("update", "Mettre à jour Claude Code", "npm i -g @anthropic-ai/claude-code@latest")],
        packages=AI_RUNTIME, prepare=[npm_global("claude", "@anthropic-ai/claude-code", "Installer Claude Code")],
        cats=("ai",), desc="Agent de code d'Anthropic dans le terminal : comprend le projet, modifie les fichiers, lance les tests. "
                           "Connexion par compte Claude ou ANTHROPIC_API_KEY."),
    tool("codex-cli", "OpenAI Codex CLI", [], ["AGENTS.md"], [
        T("start", "Lancer Codex (agent)", "codex"),
        T("exec", "Tâche non interactive", "codex exec \"${MOBCODE_MESSAGE:-Explique la structure de ce projet}\"")],
        packages=AI_RUNTIME, prepare=[npm_global("codex", "@openai/codex", "Installer Codex CLI")],
        cats=("ai",), desc="Agent de code d'OpenAI dans le terminal (compte ChatGPT ou OPENAI_API_KEY)."),
    tool("gemini-cli", "Gemini CLI", [], ["GEMINI.md"], [
        T("start", "Lancer Gemini CLI (agent)", "gemini")],
        packages=AI_RUNTIME, prepare=[npm_global("gemini", "@google/gemini-cli", "Installer Gemini CLI")],
        cats=("ai",), desc="Agent de code de Google dans le terminal (compte Google ou GEMINI_API_KEY)."),
    tool("opencode", "OpenCode", [], ["opencode.json"], [
        T("start", "Lancer OpenCode (agent)", "opencode")],
        packages=AI_RUNTIME, prepare=[npm_global("opencode", "opencode-ai", "Installer OpenCode")],
        cats=("ai",), desc="Agent de code open source, compatible avec de nombreux fournisseurs de modèles (y compris Ollama local)."),
    tool("aider", "Aider", [], [".aider.conf.yml"], [
        T("start", "Lancer Aider (pair programming)", "aider"),
        T("commit", "Aider : message de commit", "aider --commit")],
        packages=["python3", "pipx", "git", "build-base", "python3-dev"],
        prepare=[P("Installer Aider (pipx)", "command -v aider", "pipx install aider-chat && pipx ensurepath")],
        cats=("ai",), desc="Pair programming IA avec commits git automatiques. Installation lourde : préférez un projet SSH sur un petit téléphone."),
    tool("ollama", "Ollama (modèles locaux)", [], ["Modelfile"], [
        T("serve", "Démarrer le serveur Ollama", "ollama serve", background=True),
        T("pull-small", "Télécharger un petit modèle (qwen2.5-coder 1.5B)", "ollama pull qwen2.5-coder:1.5b"),
        T("chat", "Discuter avec le modèle", "ollama run ${OLLAMA_MODEL:-qwen2.5-coder:1.5b}"),
        T("list", "Modèles installés", "ollama list")],
        packages=["ollama"], cats=("ai",),
        desc="Modèles de langage hors ligne. Sur téléphone, restez sur des modèles ≤ 3B ; l'API (port 11434) sert Aider/OpenCode."),
    tool("llm-cli", "llm (CLI multi-modèles)", [], [], [
        T("ask", "Poser une question sur le fichier", "llm -s 'Explique ce code et signale les bugs.' < ${file}", scope="file"),
        T("chat", "Session de chat", "llm chat"),
        T("keys", "Configurer une clé API", "llm keys set ${LLM_PROVIDER:-openai}")],
        packages=["python3", "pipx"], prepare=[P("Installer llm", "command -v llm", "pipx install llm && pipx ensurepath")],
        cats=("ai",), desc="Interroger n'importe quel modèle (Claude, GPT, Gemini, Ollama) depuis le terminal, pipe compris."),

    # ---- Databases on the phone (no Docker: real servers in the embedded Linux)
    tool("postgres-local", "PostgreSQL local", [], [], [
        T("start", "Démarrer PostgreSQL (127.0.0.1:5432)", PG_INIT + " && " + pg_ctl("start") + " && echo 'postgres://postgres@127.0.0.1:5432/postgres'"),
        T("stop", "Arrêter", pg_ctl("stop")),
        T("psql", "Console psql", "psql -h 127.0.0.1 -U postgres ${PGDATABASE:-postgres}"),
        T("createdb", "Créer la base du projet", "createdb -h 127.0.0.1 -U postgres \"${PGDATABASE:-$(basename \"$PWD\" | tr -c 'a-zA-Z0-9_\\n' _)}\" && echo créée"),
        T("logs", "Journal du serveur", "tail -n 100 -f /var/lib/mobcode/pg/server.log", background=True)],
        packages=["postgresql18", "postgresql18-client"], cats=("database", "backend"),
        desc="Serveur PostgreSQL 18 sur le téléphone pour développer un backend hors ligne (données dans /var/lib/mobcode/pg)."),
    tool("redis-local", "Redis / Valkey local", [], [], [
        T("start", "Démarrer Redis (127.0.0.1:6379)", "redis-server --bind 127.0.0.1 --daemonize yes --dir /tmp && "
          "for i in $(seq 1 50); do redis-cli ping 2>/dev/null && exit 0; sleep 0.2; done; echo 'Redis ne répond pas'; exit 1"),
        T("stop", "Arrêter", "redis-cli shutdown nosave"),
        T("cli", "Console redis-cli", "redis-cli")],
        packages=["redis"], cats=("database", "backend"), desc="Cache / file de messages local pour le développement."),
    tool("sqlite", "SQLite", [], ["*.db", "*.sqlite", "*.sqlite3"], [
        T("open", "Ouvrir la base (sqlite3)", "sqlite3 -box ${file}", scope="file"),
        T("tables", "Tables et schéma", "sqlite3 ${file} '.tables' '.schema'", scope="file"),
        T("run-sql", "Exécuter ce fichier .sql sur ${DB:-app.db}", "sqlite3 -box \"${DB:-app.db}\" < ${file}", scope="file")],
        packages=["sqlite"], cats=("database",), desc="Ouvrir, inspecter et requêter des bases SQLite (applis mobiles, prototypes)."),
    tool("db-clients", "Clients de bases distantes", [], [], [
        T("psql", "PostgreSQL ($DATABASE_URL)", "psql \"${DATABASE_URL:?Définissez DATABASE_URL dans .mobcode/env}\""),
        T("mysql", "MySQL / MariaDB ($MYSQL_URL)", "mariadb --protocol=TCP -h \"${MYSQL_HOST:?}\" -u \"${MYSQL_USER:-root}\" -p \"${MYSQL_DB:-}\""),
        T("redis", "Redis ($REDIS_URL)", "redis-cli -u \"${REDIS_URL:?}\""),
        T("mongo", "MongoDB ($MONGO_URL)", "npx --yes mongosh \"${MONGO_URL:?}\"")],
        packages=["postgresql18-client", "mariadb-client", "redis", "nodejs", "npm"], cats=("database",),
        desc="Se connecter aux bases de staging/production (Supabase, Neon, PlanetScale, Upstash, Atlas…)."),

    # ---- Code security (supply chain)
    tool("code-security", "Sécurité du code (secrets, dépendances)", [], [], [
        T("secrets", "Chercher des secrets (gitleaks)", "gitleaks dir . --redact --no-banner -v"),
        T("secrets-git", "Secrets dans l'historique git", "gitleaks git . --redact --no-banner"),
        T("deps", "Dépendances vulnérables (OSV)", "osv-scanner scan source -r ."),
        T("sbom", "Générer un SBOM (SPDX)", "syft dir:. -o spdx-json=sbom.spdx.json && echo '→ sbom.spdx.json'"),
        T("vulns", "Vulnérabilités du projet (grype)", "grype dir:. --only-fixed"),
        T("shell", "Analyser les scripts shell", "find . -name '*.sh' -not -path './node_modules/*' -exec shellcheck {} +")],
        packages=["osv-scanner", "syft", "grype", "shellcheck", "curl"],
        prepare=[P("Installer gitleaks", "command -v gitleaks",
                   gh_latest("gitleaks/gitleaks") + " && a=$(uname -m | sed 's/aarch64/arm64/;s/x86_64/x64/') && "
                   "curl -fL https://github.com/gitleaks/gitleaks/releases/download/$v/gitleaks_${v#v}_linux_$a.tar.gz | tar xz -C /usr/local/bin gitleaks")],
        cats=("security", "devops"), desc="Avant de pousser : clés API oubliées, dépendances avec CVE connues, SBOM pour la conformité."),

    # ---- Reverse engineering & security
    tool("binary-analysis", "Analyse de binaires (ELF/PE)", [], [], [
        T("info", "Identifier le fichier", "file ${file} && echo && readelf -h ${file} 2>/dev/null | sed -n '1,20p'", scope="file"),
        T("sections", "Sections, segments, bibliothèques", "readelf -S -l -d ${file}", scope="file"),
        T("hardening", "Protections (PIE, NX, RELRO, canary)",
          "f=${file}; readelf -h \"$f\" | grep -q 'DYN' && echo 'PIE      : oui' || echo 'PIE      : non'; "
          "readelf -lW \"$f\" | grep -q 'GNU_STACK.*RWE' && echo 'NX       : non' || echo 'NX       : oui'; "
          "readelf -lW \"$f\" | grep -q GNU_RELRO && { readelf -dW \"$f\" | grep -q BIND_NOW && echo 'RELRO    : complet' || echo 'RELRO    : partiel'; } || echo 'RELRO    : aucun'; "
          "readelf -sW \"$f\" | grep -q __stack_chk_fail && echo 'Canary   : oui' || echo 'Canary   : non'", scope="file"),
        T("strings", "Chaînes lisibles", "strings -n 6 -t x ${file} | head -n 2000", scope="file"),
        T("disasm", "Désassembler (objdump, Intel)", "objdump -d -M intel --no-show-raw-insn -C ${file} | head -n 3000", scope="file"),
        T("hexdump", "Dump hexadécimal", "hexyl --length 4096 ${file}", scope="file")],
        packages=["binutils", "file", "hexyl"], cats=("security", "systems"),
        desc="Inspection statique : en-têtes, sections, protections, chaînes, désassemblage, hexdump."),
    tool("radare2", "radare2", [], [], [
        T("session", "Session interactive (analyse complète)", "r2 -AA ${file}", scope="file"),
        T("main", "Désassembler main", "r2 -AA -qc 'pdf @ main' ${file}", scope="file"),
        T("functions", "Lister les fonctions", "r2 -AA -qc 'afl' ${file}", scope="file"),
        T("imports", "Imports / exports / infos", "rabin2 -I -i -E ${file}", scope="file"),
        T("strings", "Chaînes (toutes sections)", "rabin2 -zz ${file} | head -n 2000", scope="file"),
        T("pseudo", "Pseudo-code de main (pdc)", "r2 -AA -qc 'pdc @ main' ${file}", scope="file")],
        packages=["radare2"], cats=("security", "systems"),
        desc="Framework de reverse engineering : désassemblage, graphes, pseudo-code, patch, débogage."),
    tool("apk-reverse", "Reverse Android (jadx, apktool)", [], [], [
        T("jadx", "Décompiler en Java (jadx)", "jadx -d \"${fileDir}/${fileStem}-jadx\" ${file} && echo \"→ ${fileDir}/${fileStem}-jadx\"", scope="file"),
        T("apktool", "Décoder ressources + smali (apktool)", "apktool d -f -o \"${fileDir}/${fileStem}-apktool\" ${file}", scope="file"),
        T("rebuild", "Reconstruire l'APK (apktool b)", "apktool b \"${fileDir}/${fileStem}-apktool\" -o \"${fileDir}/${fileStem}-rebuilt.apk\"", scope="file"),
        T("manifest", "Afficher le manifeste décodé", "apktool d -f -s -o /tmp/mc-apk ${file} >/dev/null && cat /tmp/mc-apk/AndroidManifest.xml", scope="file")],
        packages=["openjdk21-jre-headless", "curl", "unzip"],
        prepare=[
            P("Installer jadx", "command -v jadx",
              gh_latest("skylot/jadx") + " && curl -fL -o /tmp/jadx.zip https://github.com/skylot/jadx/releases/download/$v/jadx-${v#v}.zip"
              " && rm -rf /opt/jadx && unzip -q /tmp/jadx.zip -d /opt/jadx && ln -sf /opt/jadx/bin/jadx /usr/local/bin/jadx && rm /tmp/jadx.zip"),
            P("Installer apktool", "command -v apktool",
              gh_latest("iBotPeaches/Apktool") + " && curl -fL -o /opt/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/$v/apktool_${v#v}.jar"
              " && printf '#!/bin/sh\\nexec java -jar /opt/apktool.jar \"$@\"\\n' > /usr/local/bin/apktool && chmod +x /usr/local/bin/apktool")],
        cats=("security", "mobile"), desc="Ouvrez un .apk dans l'explorateur puis décompilez-le : code Java (jadx), smali et ressources (apktool)."),
    tool("gdb-gef", "GDB + GEF (exploitation)", [], [], [
        T("debug", "Déboguer le binaire (GEF)", "gdb -q -x /opt/gef.py ${file}", scope="file"),
        T("checksec", "checksec (GEF)", "gdb -q -batch -x /opt/gef.py -ex 'checksec' ${file}", scope="file")],
        packages=["gdb", "python3", "file", "binutils", "curl"],
        prepare=[P("Installer GEF", "[ -f /opt/gef.py ]",
                   "curl -fL -o /opt/gef.py https://raw.githubusercontent.com/hugsy/gef/main/gef.py")],
        cats=("security", "systems"), desc="GDB amélioré : registres, pile, heap, recherche de gadgets, checksec."),
    tool("yara", "YARA (détection de motifs)", [], ["*.yar"], [
        T("scan-file", "Scanner le fichier ouvert (rules.yar)", "yara -s -r ${YARA_RULES:-rules.yar} ${file}", scope="file"),
        T("scan-project", "Scanner le projet", "yara -r ${YARA_RULES:-rules.yar} .")],
        packages=["yara"], cats=("security",), desc="Règles de détection de malwares et de motifs binaires."),
    tool("upx", "UPX (packer)", [], [], [
        T("unpack", "Dépacker", "upx -d -o \"${fileDir}/${fileStem}.unpacked\" ${file}", scope="file"),
        T("pack", "Packer (taille minimale)", "upx --best -o \"${fileDir}/${fileStem}.upx\" ${file}", scope="file")],
        packages=["upx"], cats=("security", "systems"), desc="Compresser ou décompresser des exécutables packés."),
    tool("nmap", "Nmap (audit réseau)", [], [], [
        T("scan", "Scanner les ports d'une cible", "nmap -sT -Pn -T4 --top-ports 1000 -sV ${TARGET:?Définissez TARGET dans .mobcode/env}"),
        T("local", "Scanner le réseau local (découverte)", "nmap -sn ${NETWORK:-192.168.1.0/24}")],
        packages=["nmap"], cats=("security", "devops"),
        desc="Découverte et audit de services. Uniquement sur des systèmes que vous êtes autorisé à tester."),

    # ---- Embedded
    tool("avr", "AVR bare-metal (avr-gcc)", [], [], [
        T("build", "Compiler en .hex", "avr-gcc -mmcu=${MCU:-atmega328p} -DF_CPU=${F_CPU:-16000000UL} -Os -Wall -o /tmp/${fileStem}.elf ${file} "
          "&& avr-objcopy -O ihex -R .eeprom /tmp/${fileStem}.elf \"${fileDir}/${fileStem}.hex\" && avr-size --format=berkeley /tmp/${fileStem}.elf "
          "&& echo \"→ ${fileDir}/${fileStem}.hex\"", scope="file"),
        T("disasm", "Désassembler", "avr-objdump -d /tmp/${fileStem}.elf | head -n 1500", scope="file"),
        T("flash", "Flasher (avrdude, distant)", "avrdude -c ${PROGRAMMER:-arduino} -p ${MCU:-atmega328p} -P ${PORT:-/dev/ttyUSB0} -U flash:w:${fileStem}.hex", target="remote")],
        packages=["gcc-avr", "avr-libc", "binutils-avr", "avrdude"], cats=("embedded",),
        desc="Microcontrôleurs AVR (Arduino Uno/Nano) en C. Variables MCU, F_CPU, PROGRAMMER, PORT."),
    tool("arm-cortex", "ARM Cortex-M (arm-none-eabi)", [], [], [
        T("build", "Compiler (Cortex-M4, newlib-nano)", "arm-none-eabi-gcc -mcpu=${MCPU:-cortex-m4} -mthumb -Os -Wall --specs=nano.specs --specs=nosys.specs "
          "-o /tmp/${fileStem}.elf ${file} && arm-none-eabi-size /tmp/${fileStem}.elf", scope="file"),
        T("bin", "Exporter .bin", "arm-none-eabi-objcopy -O binary /tmp/${fileStem}.elf \"${fileDir}/${fileStem}.bin\" && echo \"→ ${fileDir}/${fileStem}.bin\"", scope="file"),
        T("disasm", "Désassembler", "arm-none-eabi-objdump -d -C /tmp/${fileStem}.elf | head -n 2000", scope="file"),
        T("qemu", "Exécuter dans QEMU (lm3s6965)", "qemu-system-arm -M lm3s6965evb -nographic -semihosting -kernel /tmp/${fileStem}.elf", scope="file"),
        T("flash", "Flasher (OpenOCD, distant)", "openocd -f interface/${OCD_IFACE:-stlink}.cfg -f target/${OCD_TARGET:-stm32f4x}.cfg -c \"program ${fileStem}.elf verify reset exit\"", target="remote")],
        packages=["gcc-arm-none-eabi", "newlib-arm-none-eabi", "binutils-arm-none-eabi", "qemu-system-arm", "openocd"], cats=("embedded",),
        desc="STM32, nRF52, RP2040… : compilation croisée, taille, désassemblage, émulation QEMU."),
    fw("arduino-cli", "Arduino (arduino-cli)", ["arduino", "cpp"], ["*.ino", "sketch.yaml"], [
        T("compile", "Compiler le croquis", "arduino-cli compile --fqbn ${ARDUINO_FQBN:-arduino:avr:uno} --export-binaries ."),
        T("boards", "Cartes et cores installés", "arduino-cli board listall | head -n 200"),
        T("core", "Installer un core (ESP32, RP2040…)", "arduino-cli core install ${ARDUINO_CORE:-esp32:esp32}"),
        T("lib", "Installer une bibliothèque", "arduino-cli lib install \"${ARDUINO_LIB:?Définissez ARDUINO_LIB}\""),
        T("upload", "Téléverser (distant)", "arduino-cli upload -p ${PORT:-/dev/ttyUSB0} --fqbn ${ARDUINO_FQBN:-arduino:avr:uno} .", target="remote")],
        packages=["curl", "build-base"]),
    tool("esp32", "ESP32 / ESP8266 (esptool)", [], ["sdkconfig", "sdkconfig.defaults"], [
        T("chip", "Infos de la puce (distant)", "esptool --port ${PORT:-/dev/ttyUSB0} chip-id", target="remote"),
        T("image", "Analyser une image firmware", "esptool image-info ${file}", scope="file"),
        T("idf-build", "ESP-IDF : idf.py build (distant)", "idf.py build", target="remote"),
        T("idf-flash", "ESP-IDF : flash + moniteur (distant)", "idf.py -p ${PORT:-/dev/ttyUSB0} flash monitor", target="remote")],
        packages=["python3", "pipx"], prepare=[P("Installer esptool", "command -v esptool", "pipx install esptool && pipx ensurepath")],
        cats=("embedded",), desc="Outils Espressif. Le port USB n'est pas accessible depuis Android : flash via un hôte SSH."),
    tool("micropython", "MicroPython", [], ["boot.py"], [
        T("cross", "Compiler en .mpy (mpy-cross)", "mpy-cross ${file} && echo \"→ ${fileDir}/${fileStem}.mpy\"", scope="file"),
        T("run", "Exécuter sur la carte (distant)", "mpremote connect ${PORT:-auto} run ${fileRelative}", scope="file", target="remote"),
        T("sync", "Copier le projet sur la carte (distant)", "mpremote connect ${PORT:-auto} fs cp -r . :", target="remote")],
        packages=["python3", "pipx", "build-base"],
        prepare=[P("Installer mpremote + mpy-cross", "command -v mpremote && command -v mpy-cross",
                   "pipx install mpremote && pipx install mpy-cross && pipx ensurepath")],
        cats=("embedded",), desc="Python pour microcontrôleurs (ESP32, RP2040, STM32)."),
    fw("zephyr", "Zephyr RTOS", ["c", "cpp"], ["west.yml"], [
        T("build", "west build (distant)", "west build -b ${BOARD:?Définissez BOARD} -p auto", target="remote"),
        T("flash", "west flash (distant)", "west flash", target="remote")]),

    # ---- Fortran package manager
    fw("fpm", "fpm (Fortran)", ["fortran"], ["fpm.toml"], [
        T("run", "fpm run", "fpm run"), T("test", "fpm test", "fpm test"), T("build", "fpm build", "fpm build")],
        packages=["gfortran", "git", "pipx"]),
    # ---- Documentation
    fw("sphinx", "Sphinx", ["python"], ["docs/conf.py", "conf.py"], [
        T("html", "Générer le HTML", "d=$( [ -f docs/conf.py ] && echo docs || echo . ); sphinx-build -b html \"$d\" _build/html"),
        T("serve", "Aperçu (port 8000)", "python3 -m http.server -d _build/html 8000", background=True),
        T("check", "Vérifier les liens", "d=$( [ -f docs/conf.py ] && echo docs || echo . ); sphinx-build -b linkcheck \"$d\" _build/linkcheck")],
        packages=["py3-sphinx", "python3"]),
    fw("mdbook", "mdBook", ["markdown"], ["book.toml"], [
        T("build", "Construire le livre", "mdbook build"),
        T("serve", "Aperçu en direct (port 3000)", "mdbook serve -n 0.0.0.0 -p 3000", background=True),
        T("test", "Tester les exemples Rust", "mdbook test")], packages=["mdbook"]),
    tool("doxygen", "Doxygen", ["c", "cpp", "java"], ["Doxyfile"], [
        T("gen", "Générer la documentation", "doxygen Doxyfile"),
        T("init", "Créer un Doxyfile", "[ -f Doxyfile ] || doxygen -g Doxyfile"),
        T("serve", "Aperçu (port 8000)", "python3 -m http.server -d ${DOXY_OUT:-html} 8000", background=True)],
        packages=["doxygen", "graphviz", "python3"], cats=("docs", "systems"), desc="Documentation d'API C/C++/Java depuis les commentaires."),
    tool("pandoc", "Pandoc (conversion de documents)", [], [], [
        T("html", "Markdown → HTML autonome", "pandoc -s --toc -o \"${fileDir}/${fileStem}.html\" ${file} && echo \"→ ${fileStem}.html\"", scope="file"),
        T("docx", "→ Word (.docx)", "pandoc -o \"${fileDir}/${fileStem}.docx\" ${file} && echo \"→ ${fileStem}.docx\"", scope="file"),
        T("epub", "→ EPUB", "pandoc -o \"${fileDir}/${fileStem}.epub\" ${file} && echo \"→ ${fileStem}.epub\"", scope="file"),
        T("pdf", "→ PDF (via Typst)", "pandoc --pdf-engine=typst -o \"${fileDir}/${fileStem}.pdf\" ${file} && echo \"→ ${fileStem}.pdf\"", scope="file")],
        packages=["pandoc-cli", "typst"], cats=("docs",), desc="Convertit Markdown, reStructuredText, LaTeX, Word, EPUB…"),
    tool("typst", "Typst", [], ["*.typ"], [
        T("pdf", "Compiler en PDF", "typst compile ${file} && echo \"→ ${fileDir}/${fileStem}.pdf\"", scope="file"),
        T("watch", "Compilation continue", "typst watch ${file}", scope="file", background=True)],
        packages=["typst"], cats=("docs",), desc="Composition de documents moderne, alternative rapide à LaTeX."),
    fw("vitepress", "VitePress", ["markdown", "javascript"], [".vitepress/", "docs/.vitepress/"], [
        T("dev", "Serveur de doc (aperçu)", "npx vitepress dev ${DOCS_DIR:-docs} --host", background=True),
        T("build", "Construire le site", "npx vitepress build ${DOCS_DIR:-docs}")], packages=["nodejs", "npm"]),
    tool("typedoc", "TypeDoc", ["typescript"], ["typedoc.json"], [
        T("gen", "Générer la doc d'API", "npx --yes typedoc")], packages=["nodejs", "npm"], cats=("docs", "web"),
        desc="Documentation d'API TypeScript."),
    fw("hugo", "Hugo", ["markdown"], ["hugo.toml", "hugo.yaml", "hugo.json"], [
        T("serve", "Serveur de dev (aperçu)", "hugo server --bind 0.0.0.0 -D", background=True),
        T("build", "Construire (minifié)", "hugo --minify")], packages=["hugo"]),
    fw("zola", "Zola", ["markdown"], ["config.toml"], [
        T("serve", "Serveur de dev (aperçu)", "zola serve -i 0.0.0.0", background=True),
        T("build", "Construire", "zola build")], contains="base_url", packages=["zola"]),

    # ---- Games that run in the phone's preview (web) + Python games
    fw("phaser", "Phaser (jeux web 2D)", ["javascript", "typescript"], ["package.json"], [
        T("dev", "Lancer le jeu (aperçu)", "npm run dev -- --host", background=True),
        T("build", "Build de production", "npm run build")], contains="\"phaser\"", packages=["nodejs", "npm"]),
    fw("threejs", "Three.js (3D web)", ["javascript", "typescript"], ["package.json"], [
        T("dev", "Lancer la scène (aperçu)", "npm run dev -- --host", background=True),
        T("build", "Build de production", "npm run build")], contains="\"three\"", packages=["nodejs", "npm"]),
    fw("pixijs", "PixiJS (2D web)", ["javascript", "typescript"], ["package.json"], [
        T("dev", "Lancer le jeu (aperçu)", "npm run dev -- --host", background=True),
        T("build", "Build de production", "npm run build")], contains="pixi.js", packages=["nodejs", "npm"]),
    fw("pygame", "Pygame", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("web", "Jouer dans l'aperçu (pygbag)", ".venv/bin/python -m pygbag --bind 0.0.0.0 --port 8000 .", background=True),
        T("build-web", "Exporter en web (pygbag)", ".venv/bin/python -m pygbag --build ."),
        T("run", "Exécuter (bureau, distant)", "python3 main.py", target="remote")],
        contains="pygame", packages=["python3", "py3-pip"]),
    fw("raylib", "raylib (C/C++)", ["c", "cpp"], ["CMakeLists.txt"], [
        T("build", "Compiler", CMAKE_CONF + " && cmake --build build -j\"$(nproc)\""),
        T("run", "Exécuter (bureau, distant)", "./build/$(basename \"$PWD\")", target="remote")],
        contains="raylib", packages=["raylib-dev", "cmake", "samurai", "build-base"]),
    fw("bevy", "Bevy (Rust)", ["rust"], ["Cargo.toml"], [
        T("check", "cargo check", "cargo check"),
        T("run", "Lancer (bureau, distant)", "cargo run", target="remote")], contains="bevy"),

    # ---- Mobile
    fw("expo", "Expo (React Native)", ["javascript", "typescript"], ["app.json", "app.config.js", "app.config.ts"], [
        T("start", "Expo Go (tunnel, QR code)", "npx expo start --tunnel", background=True),
        T("web", "Version web (aperçu)", "npx expo start --web --host lan", background=True),
        T("doctor", "Diagnostiquer le projet", "npx --yes expo-doctor")], contains="expo", packages=["nodejs", "npm"]),
    tool("adb", "ADB (appareils Android)", [], [], [
        T("pair", "Associer (débogage sans fil)", "adb pair ${ADB_PAIR:?Définissez ADB_PAIR=ip:port}"),
        T("connect", "Se connecter", "adb connect ${ADB_DEVICE:?Définissez ADB_DEVICE=ip:port} && adb devices -l"),
        T("install", "Installer l'APK ouvert", "adb install -r ${file}", scope="file"),
        T("logcat", "Logcat (erreurs)", "adb logcat '*:E'", background=True),
        T("shell", "Shell de l'appareil", "adb shell")],
        packages=["android-tools"], cats=("mobile", "embedded"),
        desc="Débogage sans fil d'un autre téléphone (ou du même, via « Débogage sans fil ») : installer, logs, shell."),
    # ---- AI applications (SDKs, agents, MCP servers)
    fw("anthropic-sdk", "Claude API (SDK Python)", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("run", "Exécuter l'agent", ".venv/bin/python ${MAIN:-main.py}"),
        T("test", "Tests", ".venv/bin/python -m pytest")], contains="anthropic", packages=["python3", "py3-pip"]),
    fw("anthropic-sdk-ts", "Claude API (SDK TypeScript)", ["typescript", "javascript"], ["package.json"], [
        T("run", "Exécuter", "npm start"), T("dev", "Mode dev", "npm run dev", background=True)],
        contains="@anthropic-ai/sdk", packages=["nodejs", "npm"]),
    fw("langchain", "LangChain / LangGraph", ["python"], ["requirements.txt", "pyproject.toml"], [
        T("run", "Exécuter", ".venv/bin/python ${MAIN:-main.py}"),
        T("studio", "LangGraph dev server", ".venv/bin/langgraph dev --host 0.0.0.0", background=True)],
        contains="langchain", packages=["python3", "py3-pip"]),
    fw("mcp-server", "Serveur MCP (TypeScript)", ["typescript", "javascript"], ["package.json"], [
        T("build", "Compiler", "npm run build"),
        T("inspector", "MCP Inspector (tester les outils)", "npx --yes @modelcontextprotocol/inspector node ${MCP_ENTRY:-build/index.js}", background=True)],
        contains="@modelcontextprotocol/sdk", packages=["nodejs", "npm"]),
    fw("mcp-server-py", "Serveur MCP (Python)", ["python"], ["pyproject.toml", "requirements.txt"], [
        T("dev", "MCP Inspector (mcp dev)", ".venv/bin/mcp dev ${MAIN:-server.py}", background=True),
        T("run", "Lancer le serveur (stdio)", ".venv/bin/python ${MAIN:-server.py}")],
        contains="mcp[cli]", packages=["python3", "py3-pip"]),
]

DOMAIN_DEPLOYS = [
    dep("eas", "Expo EAS (build cloud)", [
        T("android", "Build Android (cloud)", "npx --yes eas-cli build -p android --non-interactive"),
        T("ios", "Build iOS (cloud)", "npx --yes eas-cli build -p ios --non-interactive"),
        T("submit", "Publier sur les stores", "npx --yes eas-cli submit"),
        T("update", "Mise à jour OTA", "npx --yes eas-cli update --auto")], ["nodejs", "npm"],
        "Compile l'app Android/iOS sur les serveurs d'Expo : idéal depuis un téléphone.", detect=["eas.json"]),
    dep("github-pages", "GitHub Pages", [
        T("deploy", "Publier le dossier de build", "npx --yes gh-pages -d ${PAGES_DIR:-dist}")], ["nodejs", "npm", "git"],
        "Site statique gratuit sur <user>.github.io."),
    dep("github-release", "GitHub Release", [
        T("release", "Créer une release (tag courant)", "gh release create \"${TAG:-$(git describe --tags --abbrev=0)}\" --generate-notes ${RELEASE_FILES:-}")],
        ["github-cli", "git"], "Publie binaires/APK avec notes générées."),
    dep("aws", "AWS (S3, Lambda)", [
        T("s3", "Synchroniser vers S3", "aws s3 sync ${S3_DIR:-dist} \"s3://${S3_BUCKET:?Définissez S3_BUCKET}\" --delete"),
        T("lambda", "Mettre à jour une Lambda", "zip -qr /tmp/fn.zip . -x '.git/*' && aws lambda update-function-code --function-name \"${LAMBDA:?}\" --zip-file fileb:///tmp/fn.zip")],
        ["aws-cli", "zip"], "Identifiants via `aws configure` (stockés dans l'environnement Linux)."),
    dep("opentofu", "OpenTofu / Terraform", [
        T("plan", "tofu plan", "tofu init -input=false && tofu plan"),
        T("apply", "tofu apply", "tofu apply")], ["opentofu"], "Infrastructure as code.", detect=["*.tf"]),
    dep("supabase", "Supabase", [
        T("functions", "Déployer les Edge Functions", "npx --yes supabase functions deploy"),
        T("db", "Pousser les migrations", "npx --yes supabase db push")], ["nodejs", "npm"], detect=["supabase/"]),
    dep("railway", "Railway (CLI)", [T("up", "railway up", "npx --yes @railway/cli up")], ["nodejs", "npm"]),
    dep("heroku", "Heroku", [T("push", "git push heroku", "git push heroku HEAD:main")], ["git"], detect=["Procfile"]),
    dep("deno-deploy", "Deno Deploy", [T("deploy", "deployctl deploy", "deno run -A jsr:@deno/deployctl deploy")], ["deno"],
        detect=["deno.json", "deno.jsonc"]),
    dep("npm-publish", "npm (publier un paquet)", [
        T("dry", "Simulation", "npm publish --dry-run"), T("publish", "Publier", "npm publish --access public")], ["nodejs", "npm"]),
    dep("pypi", "PyPI (publier un paquet)", [
        T("build", "Construire", "python3 -m build"), T("upload", "Publier", "twine upload dist/*")], ["python3", "py3-build", "twine"]),
    dep("crates-io", "crates.io", [
        T("dry", "Simulation", "cargo publish --dry-run"), T("publish", "Publier", "cargo publish")], ["cargo"]),
    dep("app-store", "App Store / TestFlight (fastlane)", [
        T("beta", "Envoyer sur TestFlight", "fastlane beta", target="remote")], [],
        "Signature et upload sur un Mac distant (SSH)."),
]

VENV = "{ [ -x .venv/bin/python ] || python3 -m venv .venv; }"
DOMAIN_PREPARE = {
    "fpm": [P("Installer fpm (Fortran Package Manager)", "command -v fpm", "pipx install fpm && ln -sf $HOME/.local/bin/fpm /usr/local/bin/fpm")],
    "laravel": [
        P("Configurer .env, clé et base SQLite", "[ -f .env ] && grep -q '^APP_KEY=base64' .env",
          "{ [ -f .env ] || cp .env.example .env; } && php artisan key:generate --force && "
          "{ ! grep -q '^DB_CONNECTION=sqlite' .env || { mkdir -p database && touch database/database.sqlite; }; }")],
    "pygame": [P("Environnement Python (pygame système + pygbag)", "[ -x .venv/bin/python ] && .venv/bin/python -c 'import pygame, pygbag'",
                 "python3 -m venv --system-site-packages .venv && apk add --no-cache py3-pygame >/dev/null 2>&1; "
                 ".venv/bin/python -m pip install -q pygbag")],
    "arduino-cli": [P("Installer arduino-cli + core AVR", "command -v arduino-cli && arduino-cli core list | grep -q arduino:avr",
                      "{ command -v arduino-cli >/dev/null || { a=$(uname -m | sed 's/aarch64/ARM64/;s/x86_64/64bit/') && "
                      "curl -fL https://downloads.arduino.cc/arduino-cli/arduino-cli_latest_Linux_$a.tar.gz | tar xz -C /usr/local/bin arduino-cli; }; } "
                      "&& arduino-cli core update-index && arduino-cli core install arduino:avr")],
    "anthropic-sdk": [P("Environnement Python (.venv + requirements)", "[ -x .venv/bin/python ] && .venv/bin/python -c 'import anthropic'",
                        VENV + " && { [ -f requirements.txt ] && .venv/bin/pip install -q -r requirements.txt || .venv/bin/pip install -q -e .; }")],
    "langchain": [P("Environnement Python (.venv + requirements)", "[ -x .venv/bin/python ] && [ .venv/.mobcode-deps -nt requirements.txt ] 2>/dev/null",
                    VENV + " && { [ -f requirements.txt ] && .venv/bin/pip install -q -r requirements.txt || .venv/bin/pip install -q -e .; } && touch .venv/.mobcode-deps")],
    "mcp-server-py": [P("Environnement Python (.venv + mcp)", "[ -x .venv/bin/mcp ]",
                        VENV + " && { [ -f requirements.txt ] && .venv/bin/pip install -q -r requirements.txt || .venv/bin/pip install -q -e .; } && .venv/bin/pip install -q 'mcp[cli]'")],
    "phaser": "node", "threejs": "node", "pixijs": "node", "expo": "node", "anthropic-sdk-ts": "node", "mcp-server": "node", "vitepress": "node",
}

DEPLOY_DETECT = {
    "vercel": ["vercel.json", ".vercel/"], "netlify": ["netlify.toml"], "firebase": ["firebase.json"],
    "cloudflare": ["wrangler.toml", "wrangler.jsonc", "wrangler.json"], "fly": ["fly.toml"],
    "render": ["render.yaml", "railway.json", "railway.toml"], "kubernetes": ["k8s/"],
    "google-play": ["fastlane/"], "github-actions": [".github/workflows/"], "docker": ["Dockerfile"],
    "git": [".git/"],
}

# Frameworks among DOMAIN_TOOLS (fw(...)) get their domains here.
DOMAIN_META = {
    "arduino-cli": (["embedded"], "Croquis Arduino, ESP32, RP2040 avec arduino-cli (cores et bibliothèques)."),
    "zephyr": (["embedded"], "RTOS pour objets connectés (build sur hôte SSH)."),
    "sphinx": (["docs"], "Documentation Python (reStructuredText / MyST)."),
    "mdbook": (["docs"], "Livres et guides en Markdown (style Rust Book)."),
    "vitepress": (["docs", "web"], "Sites de documentation Vue rapides."),
    "hugo": (["docs", "web"], "Générateur de sites statiques ultra-rapide."),
    "zola": (["docs", "web"], "Générateur de sites statiques en un binaire."),
    "phaser": (["game", "web"], "Jeux 2D HTML5, jouables dans l'aperçu du téléphone."),
    "threejs": (["game", "web"], "Scènes et jeux 3D WebGL."),
    "pixijs": (["game", "web"], "Rendu 2D WebGL rapide pour jeux et animations."),
    "pygame": (["game"], "Jeux en Python, jouables dans l'aperçu via pygbag (WebAssembly)."),
    "raylib": (["game", "systems"], "Bibliothèque de jeux simple en C."),
    "bevy": (["game"], "Moteur de jeu ECS en Rust."),
    "expo": (["mobile"], "React Native sans configuration native : Expo Go et builds cloud."),
    "fpm": (["data", "systems"], "Projets Fortran modernes : build, tests, dépendances."),
    "anthropic-sdk": (["ai", "backend"], "Applications et agents avec l'API Claude (outils, streaming, vision)."),
    "anthropic-sdk-ts": (["ai", "backend"], "Applications et agents Claude en TypeScript."),
    "langchain": (["ai"], "Chaînes, RAG et agents à états (LangGraph)."),
    "mcp-server": (["ai"], "Exposer des outils et données aux agents IA via le Model Context Protocol."),
    "mcp-server-py": (["ai"], "Serveurs MCP en Python (FastMCP)."),
}

TOOLS_META = {}

ALPINE = "v3.24"  # keep in sync with LinuxEnv.alpineVersion (app/lib/linuxenv/linux_env.dart)

def fetch_alpine_index():
    """Downloads (once) the aarch64 APKINDEX of the pinned Alpine release."""
    import tarfile, urllib.request, io
    cache = os.path.join(os.path.dirname(__file__), ".cache", f"alpine-{ALPINE}-aarch64")
    os.makedirs(cache, exist_ok=True)
    for repo in ("main", "community"):
        dest = os.path.join(cache, f"APKINDEX.{repo}")
        if not os.path.exists(dest):
            url = f"https://dl-cdn.alpinelinux.org/alpine/{ALPINE}/{repo}/aarch64/APKINDEX.tar.gz"
            data = urllib.request.urlopen(url, timeout=60).read()
            with tarfile.open(fileobj=io.BytesIO(data)) as t:
                open(dest, "wb").write(t.extractfile("APKINDEX").read())
    return cache

def check_shell_syntax(plugins):
    """Every generated shell command (tasks, prepare steps, LSP installs) must
    parse: a quoting slip would only surface on the phone otherwise."""
    import subprocess
    bad = 0
    for m in plugins:
        cmds = [("lsp install", m["lsp"]["install"])] if m.get("lsp", {}).get("install") else []
        cmds += [(f"task {t['id']}", t["command"]) for t in m.get("tasks", [])]
        cmds += [("prepare", f"{s['check']} ; {s['run']}") for s in m.get("prepare", [])]
        for what, cmd in cmds:
            r = subprocess.run(["sh", "-n", "-c", cmd], capture_output=True, text=True)
            if r.returncode:
                bad += 1
                print(f"  shell syntax error in {m['id']} {what}: {r.stderr.strip()}")
    if bad:
        sys.exit(1)

def check_packages(plugins, index_dir):
    """Every Alpine package (or `cmd:x` provide) a plugin installs must exist
    in the pinned Alpine release, aarch64 (the phone's architecture).
    index_dir holds APKINDEX.main and APKINDEX.community."""
    names, provides = set(), set()
    for f in ("APKINDEX.main", "APKINDEX.community"):
        for line in open(os.path.join(index_dir, f), encoding="utf-8"):
            if line.startswith("P:"):
                names.add(line[2:].strip())
            elif line.startswith("p:"):
                provides.update(x.split("=")[0] for x in line[2:].split())
    bad = [(m["id"], pkg) for m in plugins for pkg in m.get("packages", [])
           if pkg not in names and pkg not in provides]
    for pid, pkg in bad:
        print(f"  unknown Alpine package {pkg!r} in {pid}")
    if bad:
        sys.exit(1)
    print(f"all packages exist in Alpine (aarch64) — {len(names)} packages indexed")


# ---- scientific, teaching, hardware and classic languages
SCI_LANGS = [
    lang("fortran", "Fortran", ["f90", "f95", "f03", "f08", "f", "for", "ftn", "F90", "F"], "fortran", "!", None,
         "fortls", inst("py3-pip pipx && pipx install fortls && ln -sf $HOME/.local/bin/fortls /usr/local/bin/fortls",
                        "pipx install fortls"), [], ["gfortran", "musl-dev", "gdb"],
         [T("run", "Compiler et exécuter", "gfortran -O2 -Wall -fcheck=all ${file} -o /tmp/${fileStem} && /tmp/${fileStem}", "file"),
          T("lapack", "Compiler avec LAPACK/BLAS", "gfortran -O2 ${file} -o /tmp/${fileStem} -llapack -lblas && /tmp/${fileStem}", "file"),
          T("debug-build", "Compiler pour GDB (-g)", "gfortran -g -O0 -fcheck=all ${file} -o /tmp/${fileStem}", "file")],
         detect=["fpm.toml"]),
    lang("lean", "Lean 4", ["lean"], "haskell", "--", ("/-", "-/"), "lake", None, ["serve"], [],
         [T("run", "Exécuter le fichier (lean --run)", "lean --run ${file}", "file"),
          T("check", "Vérifier le fichier", "lean ${file}", "file"),
          T("build", "lake build", "lake build"),
          T("exe", "lake exe (exécutable natif, distant)", "lake exe ${LEAN_EXE:-$(basename \"$PWD\" | tr A-Z a-z)}", target="remote")],
         detect=["lakefile.lean", "lakefile.toml", "lean-toolchain"]),
    lang("ada", "Ada", ["adb", "ads", "ada"], "ada", "--", None, None, packages=["gcc-gnat", "musl-dev"],
         tasks=[T("run", "Compiler et exécuter (GNAT)", "mkdir -p /tmp/gnat && gnatmake -q -D /tmp/gnat -o /tmp/${fileStem} ${file} && /tmp/${fileStem}", "file")],
         detect=["*.gpr"]),
    lang("cobol", "COBOL", ["cob", "cbl", "cpy", "cobol"], None, "*>", None, None, packages=["gnucobol"],
         tasks=[T("run", "Compiler et exécuter (format libre)", "cobc -x -free -o /tmp/${fileStem} ${file} && /tmp/${fileStem}", "file"),
                T("run-fixed", "Compiler et exécuter (format fixe)", "cobc -x -o /tmp/${fileStem} ${file} && /tmp/${fileStem}", "file")]),
    lang("nim", "Nim", ["nim", "nims", "nimble"], "nim", "#", ("#[", "]#"), None, packages=["nim", "build-base"],
         tasks=[T("run", "Compiler et exécuter", "nim c -r --hints:off -o:/tmp/${fileStem} ${file}", "file"),
                T("release", "Build release", "nim c -d:release --hints:off ${file}", "file")], detect=["*.nimble"]),
    lang("crystal", "Crystal", ["cr"], "crystal", "#", None, None, packages=["crystal", "shards"],
         tasks=[T("run", "Exécuter", "crystal run ${file}", "file"), T("spec", "crystal spec", "crystal spec")],
         detect=["shard.yml"]),
    lang("d", "D", ["d", "di"], "d", "//", C2, None, packages=["ldc", "dub", "build-base", "zlib-dev"],
         tasks=[T("run", "Compiler et exécuter (LDC)", "ldc2 -of=/tmp/${fileStem} ${file} && /tmp/${fileStem}", "file"),
                T("dub", "dub run", "dub run"), T("test", "dub test", "dub test")], detect=["dub.json", "dub.sdl"]),
    lang("octave", "Octave / MATLAB", ["m", "mat"], "matlab", "%", ("%{", "%}"), None, packages=["octave"],
         tasks=[T("run", "Exécuter (GNU Octave)", "XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/tmp} octave --no-gui --quiet ${file}", "file"),
                T("repl", "Console Octave", "XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/tmp} octave --no-gui --quiet")]),
    lang("scheme", "Scheme", ["scm", "ss", "sld", "sls"], "scheme", ";", ("#|", "|#"), None, packages=["guile"],
         tasks=[T("run", "Exécuter (Guile)", "guile --no-auto-compile ${file}", "file"), T("repl", "REPL Guile", "guile")]),
    lang("racket", "Racket", ["rkt", "rktl"], "scheme", ";", ("#|", "|#"), "racket", inst("racket && raco pkg install --auto --batch racket-langserver", "raco pkg install --auto racket-langserver"),
         ["-l", "racket-langserver"], ["racket"],
         [T("run", "Exécuter", "racket ${file}", "file"), T("test", "raco test", "raco test ${file}", "file")], detect=["info.rkt"]),
    lang("commonlisp", "Common Lisp", ["lisp", "lsp", "cl", "asd"], "lisp", ";", ("#|", "|#"), None, packages=["sbcl"],
         tasks=[T("run", "Exécuter (SBCL)", "sbcl --script ${file}", "file"), T("repl", "REPL SBCL", "sbcl")]),
    lang("prolog", "Prolog", ["pro", "prolog", "P"], "prolog", "%", C2, None, packages=["scryer-prolog"],
         tasks=[T("run", "Consulter (Scryer Prolog)", "scryer-prolog ${file}", "file")]),
    lang("verilog", "Verilog / SystemVerilog", ["v", "sv", "svh", "vh"], "verilog", "//", C2, None, packages=["iverilog", "verilator", "verilator-dev"],
         tasks=[T("sim", "Simuler (Icarus Verilog)", "iverilog -g2012 -o /tmp/${fileStem}.vvp ${file} && vvp /tmp/${fileStem}.vvp", "file"),
                T("lint", "Lint (Verilator)", "verilator --lint-only -Wall ${file}", "file"),
                T("wave", "Simuler et garder le VCD (dumpfile)", "cd ${fileDir} && iverilog -g2012 -o /tmp/${fileStem}.vvp ${file} && vvp /tmp/${fileStem}.vvp && ls *.vcd", "file")]),
    lang("vhdl", "VHDL", ["vhd", "vhdl"], "vhdl", "--", None, None,
         tasks=[T("analyze", "Analyser (GHDL, distant)", "ghdl -a ${file}", "file", target="remote"),
                T("run", "Élaborer et simuler (GHDL, distant)", "ghdl -a ${file} && ghdl -r ${GHDL_TOP:-${fileStem}}", "file", target="remote")]),
    lang("pascal", "Pascal / Delphi", ["pas", "pp", "dpr", "lpr"], "delphi", "//", ("{", "}"), None,
         tasks=[T("run", "Compiler et exécuter (Free Pascal, distant)", "fpc -o/tmp/${fileStem} ${file} && /tmp/${fileStem}", "file", target="remote")]),
    lang("idris", "Idris 2", ["idr", "lidr"], "haskell", "--", ("{-", "-}"), None, packages=["idris2"],
         tasks=[T("run", "Exécuter main", "idris2 ${file} -x main", "file"), T("check", "Vérifier les types", "idris2 --check ${file}", "file")],
         detect=["*.ipkg"]),
    lang("tcl", "Tcl", ["tcl", "tk"], "tcl", "#", None, None, packages=["tcl"],
         tasks=[T("run", "Exécuter (tclsh)", "tclsh ${file}", "file")]),
    lang("awk", "AWK", ["awk"], "awk", "#", None, None, packages=["gawk"],
         tasks=[T("run", "Exécuter sur ${AWK_INPUT:-/dev/stdin}", "gawk -f ${file} ${AWK_INPUT:-}", "file")]),
]
SCI_META = {
    "fortran": (["data", "systems", "general"], "Calcul scientifique et HPC : gfortran, LAPACK/BLAS, fpm, intelligence fortls, débogage GDB."),
    "lean": (["general", "data"], "Preuves mathématiques et programmation fonctionnelle (Lean 4, lake). Sur le téléphone : "
             "intelligence, vérification des preuves et lean --run ; les exécutables natifs passent par un hôte SSH."),
    "ada": (["systems", "embedded"], "Logiciels critiques et embarqués (GNAT)."),
    "cobol": (["backend", "general"], "Applications de gestion et mainframe (GnuCOBOL)."),
    "nim": (["systems", "general"], "Compilé, rapide, syntaxe à la Python."),
    "crystal": (["backend", "general"], "Syntaxe Ruby, performances natives."),
    "d": (["systems", "general"], "Langage système moderne (LDC, dub)."),
    "octave": (["data"], "Calcul numérique compatible MATLAB (GNU Octave)."),
    "scheme": (["general", "scripting"], "Lisp minimaliste, enseignement (SICP)."),
    "racket": (["general"], "Langage de la famille Lisp pour l'enseignement et les DSL."),
    "commonlisp": (["general"], "Lisp industriel (SBCL)."),
    "prolog": (["general", "data"], "Programmation logique, IA symbolique."),
    "verilog": (["embedded", "systems"], "Conception matérielle FPGA/ASIC : simulation Icarus, lint Verilator."),
    "vhdl": (["embedded", "systems"], "Conception matérielle (GHDL sur hôte SSH)."),
    "pascal": (["general"], "Pascal / Delphi (Free Pascal sur hôte SSH)."),
    "idris": (["general"], "Programmation avec types dépendants."),
    "tcl": (["scripting"], "Scripts et outils EDA."),
    "awk": (["scripting", "data"], "Traitement de texte et de colonnes."),
}

# ---------------------------------------------------------------- language servers
# Every install command is self-contained: it installs its own runtime
# (Node, Go, Java, Ruby…) first, so "Installer" works on a fresh phone. On the
# phone (Alpine, aarch64) binaries go to /usr/local/bin (on PATH); on an SSH
# host the usual user-level installer is used.

UNAVAILABLE_ON_PHONE = "echo '{what} n'\\''est pas disponible pour Alpine Linux ARM64 (téléphone). " \
    "Utilisez un projet SSH sur un serveur {host}. La complétion de base reste active.'; exit 1"

def npm_lsp(pkgs):
    return ("{ command -v npm >/dev/null || { command -v apk >/dev/null && apk add --no-cache nodejs npm; } "
            "|| { echo 'Node.js (npm) est requis : installez-le sur l'\\''hôte.'; exit 1; }; } "
            f"&& npm i -g {pkgs}")

def apk_or(apk, other):
    return inst(apk, other)

def fetch(url, dest):
    """Download helper usable in the install commands (curl installed on the phone)."""
    return (f"{{ command -v curl >/dev/null || apk add --no-cache curl; }} && "
            f"curl -fL --retry 3 -o {dest} {url}")

def java_jar_lsp(name, url, jre="openjdk21-jre-headless", main_args=""):
    """A language server shipped as a runnable jar: /opt/<name>.jar + wrapper."""
    return (f"{{ command -v java >/dev/null || apk add --no-cache {jre}; }} && mkdir -p /opt && "
            + fetch(url, f"/opt/{name}.jar") +
            f" && printf '#!/bin/sh\\nexec java -jar /opt/{name}.jar {main_args}\"$@\"\\n' > /usr/local/bin/{name}"
            f" && chmod +x /usr/local/bin/{name}")

PHONE = "command -v apk >/dev/null"
LSP_INSTALL = {
    "javascript": npm_lsp("typescript@6 typescript-language-server"),
    "typescript": npm_lsp("typescript@6 typescript-language-server"),
    "php": npm_lsp("intelephense"),
    "html": npm_lsp("vscode-langservers-extracted"),
    "css": npm_lsp("vscode-langservers-extracted"),
    "scss": npm_lsp("vscode-langservers-extracted"),
    "json": npm_lsp("vscode-langservers-extracted"),
    "yaml": npm_lsp("yaml-language-server"),
    "shell": npm_lsp("bash-language-server") + " && { command -v shellcheck >/dev/null || ! command -v apk >/dev/null || apk add --no-cache shellcheck; }",
    "dockerfile": npm_lsp("dockerfile-language-server-nodejs"),
    "graphql": npm_lsp("graphql-language-service-cli"),
    "vue-sfc": npm_lsp("@vue/language-server typescript@6"),
    "svelte-sfc": npm_lsp("svelte-language-server typescript@6"),
    "perl": npm_lsp("perlnavigator-server"),
    "solidity": npm_lsp("@nomicfoundation/solidity-language-server"),
    "prisma": npm_lsp("@prisma/language-server"),
    "sql": f"if {PHONE}; then apk add --no-cache go && GOBIN=/usr/local/bin go install github.com/sqls-server/sqls@latest; "
           "else go install github.com/sqls-server/sqls@latest; fi",
    "markdown": npm_lsp("remark-language-server remark remark-preset-lint-recommended"),
    "java": inst("jdtls", "echo 'Installez jdtls : https://github.com/eclipse-jdtls/eclipse.jdt.ls'; exit 1"),
    "ruby": f"if {PHONE}; then apk add --no-cache ruby ruby-dev build-base && gem install --no-document --bindir /usr/local/bin solargraph; "
            "else gem install --user-install --no-document solargraph; fi",
    "csharp": f"if {PHONE}; then apk add --no-cache dotnet10-sdk && "
              "dotnet tool update --tool-path /usr/local/bin csharp-ls; "
              "else dotnet tool update -g csharp-ls; fi",
    "fsharp": f"if {PHONE}; then apk add --no-cache dotnet10-sdk && "
              "dotnet tool update --tool-path /usr/local/bin fsautocomplete; "
              "else dotnet tool update -g fsautocomplete; fi",
    "toml": inst("taplo", "cargo install taplo-cli --locked"),
    "lua": inst("lua-language-server", "echo 'Installez lua-language-server : https://luals.github.io'; exit 1"),
    "zig": inst("zls", "echo 'Installez zls : https://github.com/zigtools/zls'; exit 1"),
    "nix": inst("nil", "nix profile install nixpkgs#nil"),
    "erlang": inst("erlang-ls", "echo 'Installez erlang_ls : https://erlang-ls.github.io'; exit 1"),
    "kotlin": f"if {PHONE}; then {{ command -v java >/dev/null || apk add --no-cache openjdk21-jre-headless; }} && "
              "apk add --no-cache unzip && " + fetch("https://github.com/fwcd/kotlin-language-server/releases/latest/download/server.zip", "/tmp/kls.zip") +
              " && rm -rf /opt/kotlin-language-server && unzip -q /tmp/kls.zip -d /opt && mv /opt/server /opt/kotlin-language-server"
              " && ln -sf /opt/kotlin-language-server/bin/kotlin-language-server /usr/local/bin/kotlin-language-server && rm /tmp/kls.zip; "
              "else echo 'Installez kotlin-language-server : https://github.com/fwcd/kotlin-language-server'; exit 1; fi",
    "clojure": f"if {PHONE}; then " + java_jar_lsp("clojure-lsp", "https://github.com/clojure-lsp/clojure-lsp/releases/latest/download/clojure-lsp-standalone.jar") +
               "; else echo 'Installez clojure-lsp : https://clojure-lsp.io'; exit 1; fi",
    "scala": f"if {PHONE}; then {{ command -v java >/dev/null || apk add --no-cache openjdk21-jdk; }} && "
             + fetch("https://github.com/coursier/launchers/raw/master/coursier", "/usr/local/bin/cs") +
             " && chmod +x /usr/local/bin/cs && cs bootstrap org.scalameta:metals_2.13:latest.release -o /usr/local/bin/metals -f; "
             "else cs install metals; fi",
    "elixir": f"if {PHONE}; then apk add --no-cache elixir unzip curl git && mix local.hex --force && mix local.rebar --force && "
              "v=$(curl -fsSL https://api.github.com/repos/elixir-lsp/elixir-ls/releases/latest | sed -n 's/.*\"tag_name\": *\"\\([^\"]*\\)\".*/\\1/p') && "
              "[ -n \"$v\" ] && " + fetch("https://github.com/elixir-lsp/elixir-ls/releases/download/$v/elixir-ls-$v.zip", "/tmp/els.zip") +
              " && rm -rf /opt/elixir-ls && mkdir -p /opt/elixir-ls && unzip -q /tmp/els.zip -d /opt/elixir-ls && chmod +x /opt/elixir-ls/*.sh"
              " && ln -sf /opt/elixir-ls/language_server.sh /usr/local/bin/elixir-ls && rm /tmp/els.zip"
              # First start compiles the server (minutes on a phone): do it now, not on the first file open.
              " && echo 'Compilation de elixir-ls (une seule fois)…' && { : | timeout 1800 /opt/elixir-ls/language_server.sh >/dev/null 2>&1; true; }; "
              "else echo 'Installez elixir-ls : https://github.com/elixir-lsp/elixir-ls'; exit 1; fi",
    "terraform": f"if {PHONE}; then apk add --no-cache unzip curl && "
                 "v=$(curl -fsSL https://checkpoint-api.hashicorp.com/v1/check/terraform-ls | sed -n 's/.*\"current_version\":\"\\([^\"]*\\)\".*/\\1/p') && "
                 "[ -n \"$v\" ] && a=$(uname -m | sed 's/aarch64/arm64/;s/x86_64/amd64/') && "
                 + fetch("https://releases.hashicorp.com/terraform-ls/$v/terraform-ls_${v}_linux_$a.zip", "/tmp/tfls.zip") +
                 " && unzip -o -q /tmp/tfls.zip terraform-ls -d /usr/local/bin && rm /tmp/tfls.zip; "
                 "else echo 'Installez terraform-ls : https://github.com/hashicorp/terraform-ls'; exit 1; fi",
    "protobuf": f"if {PHONE}; then " + fetch("https://github.com/bufbuild/buf/releases/latest/download/buf-Linux-$(uname -m)", "/usr/local/bin/buf") +
                " && chmod +x /usr/local/bin/buf; else go install github.com/bufbuild/buf/cmd/buf@latest; fi",
    "latex": f"if {PHONE}; then apk add --no-cache gcompat libgcc curl && "
             "a=$(uname -m); [ \"$a\" = x86_64 ] && f=texlab-x86_64-alpine.tar.gz || f=texlab-$a-linux.tar.gz; "
             + fetch("https://github.com/latex-lsp/texlab/releases/latest/download/$f", "/tmp/texlab.tgz") +
             " && tar xzf /tmp/texlab.tgz -C /usr/local/bin texlab && rm /tmp/texlab.tgz; "
             "else cargo install --locked texlab; fi",
    "ocaml": f"if {PHONE}; then apk add --no-cache opam ocaml build-base bash && "
             "{ [ -d ~/.opam ] || opam init -y --disable-sandboxing --bare && opam switch create default ocaml-system -y; } && "
             "opam install -y --switch=default ocaml-lsp-server && ln -sf \"$(opam var --switch=default bin)/ocamllsp\" /usr/local/bin/ocamllsp; "
             "else opam install -y ocaml-lsp-server; fi",
    "r": f"if {PHONE}; then apk add --no-cache R R-dev build-base linux-headers libxml2-dev icu-dev curl-dev && "
         "R --slave -e \"install.packages('languageserver', repos='https://cloud.r-project.org')\" && "
         "R --slave -e \"library(languageserver)\"; "
         "else R --slave -e \"install.packages('languageserver', repos='https://cloud.r-project.org')\"; fi",
    "assembly": f"if {PHONE}; then apk add --no-cache cargo openssl-dev pkgconf && cargo install --locked --root /usr/local asm-lsp; "
                "else cargo install --locked asm-lsp; fi",
    "julia": f"if {PHONE}; then " + UNAVAILABLE_ON_PHONE.format(what="Julia", host="Linux x86_64") +
             "; else julia -e 'using Pkg; Pkg.add(\"LanguageServer\")'; fi",
    "haskell": f"if {PHONE}; then " + UNAVAILABLE_ON_PHONE.format(what="haskell-language-server", host="Linux") +
               "; else ghcup install hls; fi",
    "dart": f"if {PHONE}; then " + UNAVAILABLE_ON_PHONE.format(what="Le SDK Dart", host="avec Dart ou Flutter") +
            "; else echo 'Le serveur fait partie du SDK Dart : installez Dart ou Flutter.'; exit 1; fi",
    "swift": f"if {PHONE}; then " + UNAVAILABLE_ON_PHONE.format(what="Swift", host="Linux ou macOS") +
             "; else echo 'sourcekit-lsp est fourni avec la toolchain Swift : https://swift.org/install'; exit 1; fi",
    # Lean has no musl build: the official glibc release runs through gcompat.
    # Under gcompat it believes its prefix is "/", hence the links in /lib,
    # /include and /bin. Interpreter, proofs and server work; native
    # executables (bundled clang) need a glibc host.
    "lean": f"if {PHONE}; then apk add --no-cache gcompat libstdc++ zstd tar git curl && "
            "v=$(curl -fsSL https://api.github.com/repos/leanprover/lean4/releases/latest | sed -n 's/.*\"tag_name\": *\"\\([^\"]*\\)\".*/\\1/p') && [ -n \"$v\" ] && "
            "a=$(uname -m | sed 's/aarch64/linux_aarch64/;s/x86_64/linux/') && echo \"Téléchargement de Lean $v (~250 Mo)…\" && "
            "curl -fL --retry 3 \"https://github.com/leanprover/lean4/releases/download/$v/lean-${v#v}-$a.tar.zst\" | zstd -d | tar x -C /opt && "
            "rm -rf /opt/lean && mv \"/opt/lean-${v#v}-$a\" /opt/lean && ln -sfn /opt/lean/lib/lean /lib/lean && ln -sfn /opt/lean/include /include && "
            "for b in /opt/lean/bin/*; do ln -sf \"$b\" /bin/; done && lean --version; "
            "else curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y; fi",
    "xml": f"if {PHONE}; then " + java_jar_lsp("lemminx", "https://repo.eclipse.org/content/repositories/lemminx-releases/org/eclipse/lemminx/org.eclipse.lemminx/0.31.2/org.eclipse.lemminx-0.31.2-uber.jar") +
           "; else echo 'Installez lemminx : https://github.com/eclipse/lemminx'; exit 1; fi",
}
# Markdown / SQL now use servers available on every platform.
LSP_COMMAND = {
    "markdown": ("remark-language-server", ["--stdio"]),
    "protobuf": ("buf", ["lsp", "serve"]),
}

# Servers that need options to find a global tool (TypeScript outside a
# project with node_modules/typescript).
LSP_INIT = {
    "javascript": {"tsserver": {"fallbackPath": "${npmGlobalRoot}/typescript/lib"}},
    "typescript": {"tsserver": {"fallbackPath": "${npmGlobalRoot}/typescript/lib"}},
    "vue-sfc": {"typescript": {"tsdk": "${npmGlobalRoot}/typescript/lib"}},
}

def apply_lsp_installs(plugins):
    for m in plugins:
        if m["id"] in LSP_INIT and "lsp" in m:
            m["lsp"]["init_options"] = LSP_INIT[m["id"]]
        if m["id"] in LSP_COMMAND:
            cmd, args = LSP_COMMAND[m["id"]]
            m["lsp"] = {"command": cmd, "args": args}
        if m["id"] in LSP_INSTALL and "lsp" in m:
            m["lsp"]["install"] = LSP_INSTALL[m["id"]]

# Catalog text is written in French below; plugin_i18n.json maps it to English. Manifests carry
# English in label/description and the French original in label_fr/description_fr.
I18N = json.load(open(os.path.join(os.path.dirname(__file__), "plugin_i18n.json"), encoding="utf-8"))

NAMES = {'Assembleur': 'Assembly', 'Requêtes HTTP (.http)': 'HTTP requests (.http)', 'iOS / Swift (distant)': 'iOS / Swift (remote)', 'PlatformIO (embarqué)': 'PlatformIO (embedded)', 'Analyse C/C++ (cppcheck, clang-tidy, Valgrind)': 'C/C++ analysis (cppcheck, clang-tidy, Valgrind)', 'TypeScript (projets référencés)': 'TypeScript (project references)', 'Ollama (modèles locaux)': 'Ollama (local models)', 'llm (CLI multi-modèles)': 'llm (multi-model CLI)', 'Sécurité du code (secrets, dépendances)': 'Code security (secrets, dependencies)', 'Analyse de binaires (ELF/PE)': 'Binary analysis (ELF/PE)', 'YARA (détection de motifs)': 'YARA (pattern detection)', 'Nmap (audit réseau)': 'Nmap (network audit)', 'Pandoc (conversion de documents)': 'Pandoc (document conversion)', 'Phaser (jeux web 2D)': 'Phaser (2D web games)', 'ADB (appareils Android)': 'ADB (Android devices)', 'Serveur MCP (TypeScript)': 'MCP server (TypeScript)', 'Serveur MCP (Python)': 'MCP server (Python)', 'Docker (hôte distant)': 'Docker (remote host)', 'npm (publier un paquet)': 'npm (publish a package)', 'PyPI (publier un paquet)': 'PyPI (publish a package)'}

def localize(m):
    m["name"] = NAMES.get(m["name"], m["name"])
    def pair(obj, key):
        fr = obj.get(key)
        if fr and fr in I18N:
            obj[key], obj[key + "_fr"] = I18N[fr], fr
    pair(m, "description")
    for t in m.get("tasks", []):
        pair(t, "label")
    for p in m.get("prepare", []):
        pair(p, "label")

def main():
    if os.path.isdir(ROOT):
        shutil.rmtree(ROOT)
    ids = set()
    LANGS.extend(EXTRA_LANGS)
    LANGS.extend(SCI_LANGS)
    META.update(SCI_META)
    apply_lsp_installs(LANGS)
    FRAMEWORKS.extend(EXTRA_FRAMEWORKS)
    FRAMEWORKS.extend(TOOLS)
    FRAMEWORKS.extend(DOMAIN_TOOLS)
    DEPLOYS.extend(DOMAIN_DEPLOYS)
    META.update(DOMAIN_META)
    for k, v in DOMAIN_PREPARE.items():
        PREPARE[k] = [NODE_DEPS] if v == "node" else v
    for m in DEPLOYS:
        if m["id"] in DEPLOY_DETECT:
            m["detect"] = DEPLOY_DETECT[m["id"]]
    for m in LANGS + FRAMEWORKS:
        if m["kind"] == "tool":
            continue
        cats, desc = META.get(m["id"], (["general"], None))
        m["categories"] = cats
        if desc and not (m["id"] in ("godot", "flutter")):
            m["description"] = desc
    for m in LANGS + FRAMEWORKS:
        if m["id"] in PREPARE:
            m["prepare"] = PREPARE[m["id"]]
    for m in DEPLOYS:
        m["categories"] = ["devops"]
    for m in LANGS + FRAMEWORKS + DEPLOYS:
        assert m["id"] not in ids, m["id"]
        ids.add(m["id"])
        localize(m)
        d = os.path.join(ROOT, m["id"])
        os.makedirs(d)
        with open(os.path.join(d, "plugin.json"), "w") as f:
            json.dump(m, f, ensure_ascii=False, indent=2)
            f.write("\n")
    for m in FRAMEWORKS:
        for e in m["extends"]:
            assert e in ids, f"{m['id']} extends unknown {e}"
    bundle = os.path.join(os.path.dirname(__file__), "..", "app", "assets", "plugins_bundle.json")
    os.makedirs(os.path.dirname(bundle), exist_ok=True)
    with open(bundle, "w") as f:
        json.dump(LANGS + FRAMEWORKS + DEPLOYS, f, ensure_ascii=False, separators=(",", ":"))
    tools = [m for m in FRAMEWORKS if m["kind"] == "tool"]
    print(f"{len(LANGS)} languages, {len(FRAMEWORKS) - len(tools)} frameworks, {len(tools)} tools, "
          f"{len(DEPLOYS)} deploy targets")
    if "--check-alpine" in sys.argv:
        check_packages(LANGS + FRAMEWORKS + DEPLOYS, fetch_alpine_index())
        check_shell_syntax(LANGS + FRAMEWORKS + DEPLOYS)

if __name__ == "__main__":
    main()
