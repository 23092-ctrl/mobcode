#!/usr/bin/env python3
"""Minimal deterministic LSP server for widget tests.

- initialize: completion (trigger '.') + definition + hover
- didOpen/didChange: one error diagnostic on every line containing 'BUG'
- completion: items 'printf', 'println', 'private_helper'
"""
import json, sys

def read():
    length = None
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            sys.exit(0)
        line = line.strip()
        if not line:
            break
        k, _, v = line.decode().partition(":")
        if k.lower() == "content-length":
            length = int(v)
    return json.loads(sys.stdin.buffer.read(length))

def send(msg):
    body = json.dumps(msg).encode()
    sys.stdout.buffer.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    sys.stdout.buffer.flush()

def diagnostics(uri, text):
    diags = [{"range": {"start": {"line": i, "character": 0}, "end": {"line": i, "character": len(l)}},
              "severity": 1, "message": "fake error: BUG found", "source": "fake"}
             for i, l in enumerate(text.split("\n")) if "BUG" in l]
    send({"jsonrpc": "2.0", "method": "textDocument/publishDiagnostics", "params": {"uri": uri, "diagnostics": diags}})

while True:
    m = read()
    method, mid = m.get("method"), m.get("id")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"capabilities": {
            "textDocumentSync": 1, "completionProvider": {"triggerCharacters": ["."]},
            "definitionProvider": True, "hoverProvider": True}}})
    elif method == "textDocument/didOpen":
        d = m["params"]["textDocument"]; diagnostics(d["uri"], d["text"])
    elif method == "textDocument/didChange":
        diagnostics(m["params"]["textDocument"]["uri"], m["params"]["contentChanges"][-1]["text"])
    elif method == "textDocument/completion":
        send({"jsonrpc": "2.0", "id": mid, "result": [
            {"label": l, "kind": 3, "detail": "fake"} for l in ["printf", "println", "private_helper"]]})
    elif method == "shutdown":
        send({"jsonrpc": "2.0", "id": mid, "result": None})
    elif method == "exit":
        sys.exit(0)
    elif mid is not None:
        send({"jsonrpc": "2.0", "id": mid, "result": None})
