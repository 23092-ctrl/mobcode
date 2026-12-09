#!/usr/bin/env python3
"""Runs every language server's install command in a fresh Alpine container
(the phone's distribution) and checks the server answers an LSP initialize
request. Usage: lsp_install.py [ids...]  (default: all)."""
import json, os, subprocess, sys, concurrent.futures as cf

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PLUGINS = json.load(open(os.path.join(ROOT, "app/assets/plugins_bundle.json")))
IMAGE = "alpine:3.24"

def handshake_body(init):
    params = {"processId": None, "rootUri": "file:///w/workspace", "capabilities": {}}
    if init:
        params["initializationOptions"] = init
    return json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": params})

def run(m):
    lsp = m["lsp"]
    cmd = " ".join("'" + a.replace("'", "'\\''") + "'" for a in [lsp["command"], *lsp["args"]])
    pk = " ".join(m.get("packages", []))
    body = handshake_body(lsp.get("init_options")).replace("'", "'\\''")
    script = (
        "set -e; mkdir -p /w/workspace; cd /w/workspace; "
        + (f"apk add --no-cache {pk} >/tmp/pk.log 2>&1 || {{ tail -5 /tmp/pk.log; exit 3; }}; " if pk else "")
        + f"( {lsp['install']} ) >/tmp/inst.log 2>&1 || {{ echo INSTALL_FAILED; grep -iE 'error|fail|not found' /tmp/inst.log | tail -25; exit 4; }}; "
        + f"command -v {lsp['command']} >/dev/null || {{ echo NOT_ON_PATH; tail -5 /tmp/inst.log; exit 5; }}; "
        # Same substitution as the app (LspManager._initOptions).
        + f"body=$(printf '%s' '{body}' | sed \"s#\\${{npmGlobalRoot}}#$(npm root -g 2>/dev/null)#g\"); "
        + "len=$(printf '%s' \"$body\" | wc -c); "
        + f"set +e; ( printf 'Content-Length: %s\\r\\n\\r\\n%s' \"$len\" \"$body\"; sleep 90 ) | timeout 100 {cmd} 2>/tmp/err | cat > /tmp/out; "
        + "grep -q '\"capabilities\"' /tmp/out && echo HANDSHAKE_OK || { echo NO_HANDSHAKE; head -c 600 /tmp/out; tail -8 /tmp/err; exit 6; }"
    )
    try:
        r = subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", IMAGE, "sh", "-lc", script],
                           capture_output=True, text=True, timeout=3600)
        out = (r.stdout + r.stderr).strip()
        return m["id"], r.returncode, out
    except subprocess.TimeoutExpired:
        return m["id"], -1, "TIMEOUT"

def main():
    want = set(sys.argv[1:])
    todo = [m for m in PLUGINS if m.get("lsp") and m["lsp"].get("install") and (not want or m["id"] in want)]
    fails = 0
    with cf.ThreadPoolExecutor(int(os.environ.get("JOBS", "6"))) as ex:
        for id, code, out in ex.map(run, todo):
            ok = code == 0
            fails += not ok
            print(f"{'PASS' if ok else 'FAIL'}  {id:14} {out.splitlines()[-1] if ok else ''}", flush=True)
            if not ok:
                print("      " + out.replace("\n", "\n      ")[-1500:], flush=True)
    print(f"\n{fails} échec(s)")

main()
