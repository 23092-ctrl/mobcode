#!/usr/bin/env python3
"""Alpine conformance bench: runs the catalog's real task commands, exactly as
MobCode's Run does on the phone (same Alpine release, same packages, same
ready-checks, same /etc/profile.d environment), inside clean containers.

    python3 app/test/... (dump templates first, see README in this folder)
    python3 tools/conformance/run.py [scenario ...]

Each scenario installs the packages the plugins declare, then runs task
commands and checks their output. A failure means a user on the phone would
hit the same failure.
"""
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import shutil
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
BUNDLE = json.load(open(os.path.join(ROOT, "app/assets/plugins_bundle.json")))
PLUGINS = {m["id"]: m for m in BUNDLE}
TEMPLATES = os.path.join(HERE, ".templates")
IMAGE = "alpine:3.24"

LINUX_ENV = open(os.path.join(ROOT, "app/lib/linuxenv/linux_env.dart"), encoding="utf-8").read()


def _between(src, start, end):
    i = src.index(start) + len(start)
    return src[i:src.index(end, i)]


# The exact files the app writes into the phone's Linux (_configure).
SHIM = _between(LINUX_ENV, "node-android.cjs')).writeAsString(r'''", "''');")
CLANGD = _between(LINUX_ENV, "clangd/config.yaml')).writeAsString(r'''", "''');")
PROFILE = _between(LINUX_ENV, "profile.d/mobcode.sh')).writeAsString(r'''", "''');")


def q(s):
    return "'" + s.replace("'", "'\\''") + "'"


def resolve(cmd, file=None, workspace="/w"):
    """Same rules as resolveTask (Dart) / task::resolve (Rust)."""
    def var(m):
        name = m.group(1)
        if re.match(r"^[A-Z_]", name) or re.search(r"[^A-Za-z0-9]", name):
            return m.group(0)
        rel = os.path.relpath(file, workspace) if file else None
        values = {
            "workspace": workspace,
            "file": file,
            "fileRelative": rel,
            "fileBasename": os.path.basename(file) if file else None,
            "fileStem": os.path.splitext(os.path.basename(file))[0] if file else None,
            "fileDir": os.path.dirname(file) if file else None,
        }
        if values.get(name) is None:
            raise ValueError(f"variable ${{{name}}} unavailable")
        return q(values[name])
    return re.sub(r"\$\{([^}]*)\}", var, cmd)


def prepare_steps(plugin_id):
    m = PLUGINS[plugin_id]
    seen, out = set(), []
    for pid in m.get("extends", []) + [plugin_id]:
        for p in PLUGINS.get(pid, {}).get("prepare", []):
            if p["run"] not in seen:
                seen.add(p["run"])
                out.append(p)
    return out


def with_preparation(command, steps):
    """Mirror of withPreparation() in app/lib/run/task_launcher.dart."""
    b = ""
    for s in steps:
        b += (f"{{ {s['check']}; }} >/dev/null 2>&1 || {{ printf '\\033[36m▶ %s\\033[0m\\n' {q(s['label'])}; "
              f"{s['run']}; }} || exit $?; ")
    b += "[ -f .venv/bin/activate ] && . .venv/bin/activate; "
    b += '[ -d node_modules/.bin ] && export PATH="$PWD/node_modules/.bin:$PATH"; '
    return b + command


def task_cmd(plugin_id, task_id, file=None):
    t = next(t for t in PLUGINS[plugin_id]["tasks"] if t["id"] == task_id)
    return with_preparation(resolve(t["command"], file), prepare_steps(plugin_id))


def packages(*plugin_ids):
    pk = []
    for pid in plugin_ids:
        for p in [pid] + PLUGINS[pid].get("extends", []):
            for x in PLUGINS.get(p, {}).get("packages", []):
                if x not in pk:
                    pk.append(x)
    return pk


# --------------------------------------------------------------- scenarios
# step = (label, shell command, expected substring in output or None)
def S(name, pkgs, files=None, template=None, steps=()):
    return {"name": name, "packages": pkgs, "files": files or {}, "template": template, "steps": list(steps)}


SERVER = "( {cmd} ) > /tmp/srv.log 2>&1 & for i in $(seq 1 60); do sleep 1; wget -q -O- http://127.0.0.1:{port}/ 2>/dev/null && break; done; echo; cat /tmp/srv.log | tail -5; kill %1 2>/dev/null"

SCENARIOS = [
    S("c", packages("c"), {"hello.c": '#include <stdio.h>\nint main(void){ printf("Bonjour C %d\\n", 6*7); return 0; }\n'},
      steps=[("run file", task_cmd("c", "run", "/w/hello.c"), "Bonjour C 42"),
             ("clangd parses <stdio.h>", "apk add --no-cache cmd:clangd >/dev/null && clangd --check=hello.c --check-locations=false 2>&1 | tail -3", "All checks completed, 0 errors")]),
    S("cpp-single", packages("cpp"), {"main.cpp": '#include <iostream>\n#include <vector>\n#include <numeric>\nint main(){ std::vector<int> v{1,2,3}; std::cout << "Bonjour C++ " << std::accumulate(v.begin(), v.end(), 0) << std::endl; }\n'},
      steps=[("run file", task_cmd("cpp", "run", "/w/main.cpp"), "Bonjour C++ 6"),
             ("clangd parses <iostream>", "apk add --no-cache cmd:clangd >/dev/null && clangd --check=main.cpp --check-locations=false 2>&1 | tail -3", "All checks completed, 0 errors"),
             ("C++20 (format, concepts) compiles", task_cmd("cpp", "run", "/w/modern.cpp"), "sum=6"),
             ("clangd accepts C++20", "clangd --check=modern.cpp --check-locations=false 2>&1 | tail -3", "All checks completed, 0 errors"),
             ("strict warnings task", task_cmd("cpp", "strict", "/w/main.cpp"), None),
             ("stdin interactive", "printf '7\\n' | sh -c " + q(resolve("c++ -std=c++20 ${file} -o /tmp/${fileStem}", "/w/io.cpp") + " && /tmp/io"), "x2=14")]),
    S("cpp-cmake", packages("cmake", "cpp-quality"), template="cmake-cpp",
      steps=[("configure+build (prepare)", task_cmd("cmake", "build"), None),
             ("compile_commands for clangd", "ls compile_commands.json", "compile_commands.json"),
             ("ctest", task_cmd("cmake", "test"), "100% tests passed"),
             ("run binary", "./build/demo", "Bonjour, demo !"),
             ("clangd with compile db", "apk add --no-cache cmd:clangd >/dev/null && clangd --check=src/main.cpp --check-locations=false 2>&1 | tail -3", "All checks completed, 0 errors"),
             ("cppcheck", task_cmd("cpp-quality", "cppcheck"), None)]),
    S("python", packages("python"), template="python",
      steps=[("run file", task_cmd("python", "run", "/w/main.py"), "Bonjour, demo !"),
             ("pytest via venv prepare", task_cmd("python", "test"), "passed"),
             ("venv created", "ls .venv/bin/python && cat .venv/.mobcode-deps >/dev/null && echo venv-ok", "venv-ok")]),
    S("node-express", packages("express"), template="node",
      steps=[("npm start (prepare: npm install)", task_cmd("express", "start").replace("npm start", "") + SERVER.format(cmd="npm start", port=3000), "Bonjour depuis demo"),
             ("deps not reinstalled", task_cmd("javascript", "run", "/w/index.js").replace("node '/w/index.js'", "echo SKIP-OK"), "SKIP-OK")]),
    S("ts-node", packages("typescript", "eslint", "vitest"), template="ts-node",
      steps=[("vitest (prepare: npm install)", task_cmd("vitest", "test"), "passed"),
             ("tsc --noEmit", task_cmd("typescript", "check"), None),
             ("eslint", task_cmd("eslint", "lint"), None)]),
    S("react-vite-build", packages("react"), template="react",
      steps=[("vite build", task_cmd("react", "build"), "built in")]),
    S("java-single", packages("java"), {"Hello.java": 'public class Hello { public static void main(String[] a){ System.out.println("Bonjour Java " + Runtime.version().feature()); } }\n'},
      steps=[("run file", task_cmd("java", "run", "/w/Hello.java"), "Bonjour Java 21")]),
    S("java-maven", packages("maven"), template="java-maven",
      steps=[("mvn test", task_cmd("maven", "test"), "BUILD SUCCESS")]),
    S("rust", packages("rust"), template="rust",
      steps=[("cargo run", task_cmd("rust", "run"), "Bonjour depuis demo"), ("cargo test", task_cmd("rust", "test"), "test result: ok")]),
    S("go", packages("go"), template="go", steps=[("go build", task_cmd("go", "build"), None), ("go vet", task_cmd("go-quality", "vet"), None)]),
    S("php", packages("php"), {"i.php": '<?php echo "Bonjour PHP " . PHP_MAJOR_VERSION . "\\n";'},
      steps=[("run file", task_cmd("php", "run", "/w/i.php"), "Bonjour PHP 8")]),
    S("ruby", packages("ruby"), {"r.rb": 'puts "Bonjour Ruby #{RUBY_VERSION[0]}"\n'}, steps=[("run file", task_cmd("ruby", "run", "/w/r.rb"), "Bonjour Ruby")]),
    S("lua", packages("lua"), {"l.lua": 'print("Bonjour Lua")\n'}, steps=[("run file", task_cmd("lua", "run", "/w/l.lua"), "Bonjour Lua")]),
    S("shell", packages("shell"), {"s.sh": 'echo "Bonjour $((6*7))"\n'}, steps=[("run file", task_cmd("shell", "run", "/w/s.sh"), "Bonjour 42")]),
    S("godot-lint", packages("godot"), template="godot",
      steps=[("gdlint (prepare: gdtoolkit)", task_cmd("godot", "lint"), None),
             ("gdformat --check", "export PATH=$HOME/.local/bin:$PATH; gdformat --check scripts/ 2>&1 | tail -2", None)]),
    # ---- domain toolkits (AI, docs, games, embedded, reverse engineering)
    S("claude-agent", packages("anthropic-sdk"), template="claude-agent",
      steps=[("pytest (prepare: venv + anthropic)", task_cmd("anthropic-sdk", "test"), "2 passed")]),
    S("mcp-server-ts", packages("mcp-server"), template="mcp-server-ts",
      steps=[("build (prepare: npm install)", task_cmd("mcp-server", "build"), None),
             ("MCP initialize + tools/list",
              "( printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"t\",\"version\":\"1\"}}}' "
              "'{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}' '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}'; sleep 3 ) | timeout 10 node build/index.js",
              "word_count")]),
    S("phaser-game", packages("phaser"), template="phaser-game",
      steps=[("vite build (prepare: npm install)", task_cmd("phaser", "build"), "built in")]),
    S("avr-blink", packages("avr", "make"), template="avr-blink",
      steps=[("make → firmware.hex", "make", "text"), ("hex produced", "head -c 11 firmware.hex", ":")]),
    S("mkdocs-docs", packages("mkdocs"), template="mkdocs-docs",
      steps=[("mkdocs build", task_cmd("mkdocs", "build") + " 2>&1 && ls site/index.html", "site/index.html")]),
    S("arm-cortex", packages("arm-cortex"), {"fw.c": "volatile int ticks; int main(void){ for(;;) ticks++; }\n"},
      steps=[("cross-compile", task_cmd("arm-cortex", "build", "/w/fw.c"), "text"),
             ("disassemble", task_cmd("arm-cortex", "disasm", "/w/fw.c") + " | grep -m1 '<main>:'", "<main>")]),
    S("reverse", packages("binary-analysis", "radare2") + ["build-base"],
      {"crackme.c": '#include <stdio.h>\n#include <string.h>\nint main(int c,char**v){ if(c>1&&!strcmp(v[1],"s3cr3t")) puts("ok"); else puts("no"); return 0; }\n'},
      steps=[("build target", "cc -O0 -o crackme crackme.c && echo built", "built"),
             ("file + ELF header", task_cmd("binary-analysis", "info", "/w/crackme"), "ELF"),
             ("hardening", task_cmd("binary-analysis", "hardening", "/w/crackme"), "PIE"),
             ("strings finds secret", task_cmd("binary-analysis", "strings", "/w/crackme") + " | grep s3cr3t", "s3cr3t"),
             ("radare2 functions", task_cmd("radare2", "functions", "/w/crackme"), "main"),
             ("radare2 disasm main", task_cmd("radare2", "main", "/w/crackme"), "strcmp")]),
    S("ai-agents", packages("claude-code", "codex-cli", "gemini-cli"),
      steps=[("Claude Code installs", with_preparation("claude --version", prepare_steps("claude-code")), "Claude Code"),
             ("Codex installs", with_preparation("codex --version", prepare_steps("codex-cli")), "codex"),
             ("Gemini CLI installs", with_preparation("gemini --version", prepare_steps("gemini-cli")), ".")]),
    S("databases", packages("postgres-local", "redis-local", "sqlite"), {"q.sql": "create table t(x int); insert into t values (42); select x from t;\n"},
      steps=[("PostgreSQL starts (mmap shm)", task_cmd("postgres-local", "start"), "postgres://"),
             ("psql query", "psql -h 127.0.0.1 -U postgres -Atc 'select 6*7'", "42"),
             ("createdb", task_cmd("postgres-local", "createdb"), "créée"),
             ("PostgreSQL stops", task_cmd("postgres-local", "stop"), "server stopped"),
             ("Redis starts", task_cmd("redis-local", "start"), "PONG"),
             ("SQLite runs a .sql file", task_cmd("sqlite", "run-sql", "/w/q.sql"), "42")]),
    S("code-security", packages("code-security") + ["git"],
      {"config.py": 'GITHUB_TOKEN = "ghp_' + 'R7wXq2LmZp9VbT4kYs8NcJd3HfGa6Ue1Qo0i"\n',
       "requirements.txt": "django==2.2.0\n"},
      steps=[("gitleaks finds the key (prepare: install)", task_cmd("code-security", "secrets") + "; true", "github-pat"),
             ("OSV finds vulnerable django", task_cmd("code-security", "deps") + "; true", "GHSA"),
             ("SBOM", task_cmd("code-security", "sbom"), "sbom.spdx.json")]),
    S("php-web", packages("php", "composer", "phpunit"), template="php-web",
      steps=[("phpunit (prepare: composer install)", task_cmd("phpunit", "test"), "OK (1 test"),
             ("extensions", "php -m", "mbstring"),
             ("page served", SERVER.format(cmd=task_cmd("php", "serve"), port=8000), "Bonjour, monde"),
             ("lint project", task_cmd("php", "lint-all"), None)]),
    S("laravel", packages("composer", "laravel"),
      steps=[("composer create-project", task_cmd("composer", "laravel-new"), None),
             ("artisan test (prepare: .env + key)", "cd laravel-app && " + task_cmd("laravel", "test"), "passed"),
             ("artisan migrate (sqlite)", "cd laravel-app && " + task_cmd("laravel", "migrate"), None),
             ("artisan serve", "cd laravel-app && " + SERVER.format(cmd=task_cmd("laravel", "serve"), port=8000), "Server running")]),
    # ---- scientific / classic languages
    S("fortran", packages("fortran"), {"hello.f90": "program hello\n  implicit none\n  integer :: i, s = 0\n  do i = 1, 6\n    s = s + i\n  end do\n  print '(a,i0)', 'Bonjour Fortran ', s * 2\nend program hello\n"},
      steps=[("run file", task_cmd("fortran", "run", "/w/hello.f90"), "Bonjour Fortran 42"),
             ("fortls (LSP install)", PLUGINS["fortran"]["lsp"]["install"] + " >/dev/null 2>&1; fortls --version", ".")]),
    S("ada", packages("ada"), {"hello.adb": 'with Ada.Text_IO; use Ada.Text_IO;\nprocedure Hello is\nbegin\n   Put_Line ("Bonjour Ada");\nend Hello;\n'},
      steps=[("run file", task_cmd("ada", "run", "/w/hello.adb"), "Bonjour Ada")]),
    S("cobol", packages("cobol"), {"hello.cob": "IDENTIFICATION DIVISION.\nPROGRAM-ID. HELLO.\nPROCEDURE DIVISION.\n    DISPLAY 'Bonjour COBOL'.\n    STOP RUN.\n"},
      steps=[("run file (free)", task_cmd("cobol", "run", "/w/hello.cob"), "Bonjour COBOL")]),
    S("nim", packages("nim"), {"hello.nim": 'echo "Bonjour Nim ", 6 * 7\n'},
      steps=[("run file", task_cmd("nim", "run", "/w/hello.nim"), "Bonjour Nim 42")]),
    S("crystal", packages("crystal"), {"hello.cr": 'puts "Bonjour Crystal #{6 * 7}"\n'},
      steps=[("run file", task_cmd("crystal", "run", "/w/hello.cr"), "Bonjour Crystal 42")]),
    S("d", packages("d"), {"hello.d": 'import std.stdio;\nvoid main() { writeln("Bonjour D ", 6 * 7); }\n'},
      steps=[("run file", task_cmd("d", "run", "/w/hello.d"), "Bonjour D 42")]),
    S("octave", packages("octave"), {"calc.m": "x = [1 2 3];\nprintf('Bonjour Octave %d\\n', sum(x) * 7);\n"},
      steps=[("run file", task_cmd("octave", "run", "/w/calc.m"), "Bonjour Octave 42")]),
    S("lisps", packages("scheme", "commonlisp", "racket"),
      {"a.scm": '(display "Bonjour Scheme")\n(newline)\n', "b.lisp": '(format t "Bonjour Lisp ~a~%" (* 6 7))\n', "c.rkt": '#lang racket\n(displayln "Bonjour Racket")\n'},
      steps=[("guile", task_cmd("scheme", "run", "/w/a.scm"), "Bonjour Scheme"),
             ("sbcl", task_cmd("commonlisp", "run", "/w/b.lisp"), "Bonjour Lisp 42"),
             ("racket", task_cmd("racket", "run", "/w/c.rkt"), "Bonjour Racket")]),
    S("prolog", packages("prolog"), {"f.pro": "f(0, 1).\nf(N, F) :- N > 0, M is N - 1, f(M, G), F is N * G.\n:- initialization((f(5, X), write(X), nl, halt)).\n"},
      steps=[("run file", task_cmd("prolog", "run", "/w/f.pro"), "120")]),
    S("verilog", packages("verilog"), {"tb.v": 'module tb;\n  reg [7:0] a = 20, b = 22;\n  initial begin\n    $display("sum=%0d", a + b);\n    $finish;\n  end\nendmodule\n'},
      steps=[("simulate (iverilog)", task_cmd("verilog", "sim", "/w/tb.v"), "sum=42"),
             ("lint (verilator)", task_cmd("verilog", "lint", "/w/tb.v") + " && echo lint-ok", "lint-ok")]),
    S("idris-tcl-awk", packages("idris", "tcl", "awk"),
      {"h.idr": 'main : IO ()\nmain = putStrLn "Bonjour Idris"\n', "h.tcl": 'puts "Bonjour Tcl [expr {6*7}]"\n', "h.awk": 'BEGIN { print "Bonjour AWK", 6*7 }\n'},
      steps=[("idris2", task_cmd("idris", "run", "/w/h.idr"), "Bonjour Idris"),
             ("tclsh", task_cmd("tcl", "run", "/w/h.tcl"), "Bonjour Tcl 42"),
             ("gawk", task_cmd("awk", "run", "/w/h.awk"), "Bonjour AWK 42")]),
]


def run(scenario, keep=False):
    work = tempfile.mkdtemp(prefix="mobcode-conf-")
    try:
        if scenario["template"]:
            shutil.copytree(os.path.join(TEMPLATES, scenario["template"]), work, dirs_exist_ok=True)
        for rel, content in scenario["files"].items():
            os.makedirs(os.path.dirname(os.path.join(work, rel)), exist_ok=True)
            open(os.path.join(work, rel), "w").write(content)
        if scenario["name"] == "cpp-single":
            open(os.path.join(work, "modern.cpp"), "w").write(
                '#include <concepts>\n#include <format>\n#include <iostream>\n#include <vector>\n'
                'template <std::integral T> T sum(const std::vector<T>& v) { T s{}; for (auto x : v) s += x; return s; }\n'
                'int main() { std::cout << std::format("sum={}", sum(std::vector<int>{1, 2, 3})) << "\\n"; }\n')
            open(os.path.join(work, "io.cpp"), "w").write('#include <iostream>\nint main(){int n; std::cin>>n; std::cout<<"x2="<<n*2<<"\\n";}\n')
        cfg = os.path.join(work, ".mobcode-cfg")
        os.makedirs(cfg)
        open(os.path.join(cfg, "node-android.cjs"), "w").write(SHIM)
        open(os.path.join(cfg, "profile.sh"), "w").write(PROFILE)
        open(os.path.join(cfg, "clangd.yaml"), "w").write(CLANGD)
        script = ["set -u", "mkdir -p /etc/mobcode && cp /w/.mobcode-cfg/node-android.cjs /etc/mobcode/",
                  "cp /w/.mobcode-cfg/profile.sh /etc/profile.d/mobcode.sh",
                  "mkdir -p /root/.config/clangd && cp /w/.mobcode-cfg/clangd.yaml /root/.config/clangd/config.yaml", "cd /w",
                  f"apk add --no-cache {' '.join(scenario['packages'])} >/tmp/apk.log 2>&1 || {{ echo '###APK FAILED'; tail -5 /tmp/apk.log; exit 1; }}"]
        for label, cmd, _ in scenario["steps"]:
            script.append(f"echo '###STEP {label}'")
            script.append(f"( cd /w && sh -lc {q(cmd)} ) 2>&1 | tail -40; echo \"###EXIT $?\"")
        t0 = time.time()
        p = subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "-v", f"{work}:/w", IMAGE, "sh", "-c", "\n".join(script)],
                           capture_output=True, text=True, timeout=1800)
        out = p.stdout + p.stderr
        dt = time.time() - t0
        if "###APK FAILED" in out:
            return [("apk add " + " ".join(scenario["packages"]), False, out[out.index("###APK FAILED"):][:600])], dt
        results = []
        chunks = out.split("###STEP ")[1:]
        if len(chunks) < len(scenario["steps"]):
            return [("container", False, out[-1500:])], dt
        for (label, _, expect), chunk in zip(scenario["steps"], chunks):
            body = chunk.split("\n", 1)[1] if "\n" in chunk else ""
            m = re.search(r"###EXIT (\d+)", body)
            code = int(m.group(1)) if m else -1
            ok = code == 0 and (expect is None or expect in body)
            results.append((label, ok, body[-900:]))
        return results, dt
    finally:
        if not keep:
            subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "-v", f"{work}:/w", IMAGE, "rm", "-rf", "/w/node_modules", "/w/.venv", "/w/build", "/w/target"], capture_output=True)
            shutil.rmtree(work, ignore_errors=True)


def main():
    wanted = sys.argv[1:]
    failures = 0
    for sc in SCENARIOS:
        if wanted and sc["name"] not in wanted:
            continue
        results, dt = run(sc)
        for label, ok, body in results:
            print(f"{'PASS' if ok else 'FAIL'}  {sc['name']:<16} {label}")
            if not ok:
                failures += 1
                print("      " + body.strip().replace("\n", "\n      ")[-900:])
        print(f"      ({dt:.0f}s)")
    print(f"\n{failures} échec(s)")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
