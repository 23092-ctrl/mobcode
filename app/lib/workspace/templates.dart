/// Starter projects. Each template is a small, *working* project whose
/// tasks are picked up by the plugin detection (package.json → Node/React,
/// pubspec.yaml → Flutter, ...), so "Run" works right after creation.
class ProjectTemplate {
  final String id;
  final String name;
  final String description;

  /// File name used to pick the icon (via FileIcon).
  final String iconFile;
  final Map<String, String> files;

  /// File opened right after creation.
  final String entry;

  const ProjectTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.iconFile,
    required this.files,
    required this.entry,
  });

  /// Files with `{{name}}` (display name) and `{{pkg}}` (package-safe
  /// snake_case identifier, required by pubspec/Cargo/go.mod) substituted.
  Map<String, String> render(String projectName) {
    final pkg = packageName(projectName);
    return files.map(
      (path, content) => MapEntry(path, content.replaceAll('{{pkg}}', pkg).replaceAll('{{name}}', projectName)),
    );
  }

  static String packageName(String name) {
    var s = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_').replaceAll(RegExp(r'_+'), '_');
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    if (s.isEmpty) s = 'app';
    if (RegExp(r'^[0-9]').hasMatch(s)) s = 'app_$s';
    return s;
  }
}

const _pyGitignore = '__pycache__/\n*.pyc\n.venv/\n.env\n';
const _nodeGitignore = 'node_modules/\ndist/\n.env\n';

const projectTemplates = <ProjectTemplate>[
  ProjectTemplate(
    id: 'empty',
    name: 'Projet vide',
    description: 'Un dossier avec un README',
    iconFile: 'README.md',
    entry: 'README.md',
    files: {'README.md': '# {{name}}\n'},
  ),
  ProjectTemplate(
    id: 'python',
    name: 'Python',
    description: 'Script + tests pytest',
    iconFile: 'main.py',
    entry: 'main.py',
    files: {
      'main.py': '''def greet(name: str) -> str:
    return f"Bonjour, {name} !"


def main() -> None:
    print(greet("{{name}}"))


if __name__ == "__main__":
    main()
''',
      'test_main.py': '''from main import greet


def test_greet():
    assert greet("Ada") == "Bonjour, Ada !"
''',
      'requirements.txt': 'pytest>=8\n',
      'README.md': '# {{name}}\n\n```sh\npython3 main.py\npython3 -m pytest\n```\n',
      '.gitignore': _pyGitignore,
    },
  ),
  ProjectTemplate(
    id: 'fastapi',
    name: 'FastAPI',
    description: 'API REST Python avec rechargement',
    iconFile: 'main.py',
    entry: 'main.py',
    files: {
      'main.py': '''from fastapi import FastAPI

app = FastAPI(title="{{name}}")


@app.get("/")
def root():
    return {"message": "Bonjour depuis {{name}}"}


@app.get("/items/{item_id}")
def read_item(item_id: int, q: str | None = None):
    return {"item_id": item_id, "q": q}
''',
      'requirements.txt': 'fastapi>=0.110\nuvicorn[standard]>=0.29\n',
      'README.md': '# {{name}}\n\n```sh\npip install -r requirements.txt\npython3 -m uvicorn main:app --reload\n```\n',
      '.gitignore': _pyGitignore,
    },
  ),
  ProjectTemplate(
    id: 'node',
    name: 'Node.js · Express',
    description: 'Serveur web minimal',
    iconFile: 'index.js',
    entry: 'index.js',
    files: {
      'package.json': '''{
  "name": "{{pkg}}",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "start": "node index.js",
    "dev": "node --watch index.js"
  },
  "dependencies": {
    "express": "^4.19.2"
  }
}
''',
      'index.js': '''import express from 'express';

const app = express();
const port = process.env.PORT ?? 3000;

app.get('/', (req, res) => {
  res.json({ message: 'Bonjour depuis {{name}}' });
});

app.listen(port, '0.0.0.0', () => {
  console.log(`Serveur prêt sur http://localhost:\${port}`);
});
''',
      'README.md': '# {{name}}\n\n```sh\nnpm install\nnpm run dev\n```\n',
      '.gitignore': _nodeGitignore,
    },
  ),
  ProjectTemplate(
    id: 'react',
    name: 'React · Vite',
    description: 'Application web React',
    iconFile: 'App.jsx',
    entry: 'src/App.jsx',
    files: {
      'package.json': '''{
  "name": "{{pkg}}",
  "private": true,
  "version": "0.0.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview"
  },
  "dependencies": {
    "react": "^18.3.1",
    "react-dom": "^18.3.1"
  },
  "devDependencies": {
    "@vitejs/plugin-react": "^4.3.1",
    "vite": "^5.4.0"
  }
}
''',
      'vite.config.js': '''import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({ plugins: [react()] });
''',
      'index.html': '''<!doctype html>
<html lang="fr">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>{{name}}</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.jsx"></script>
  </body>
</html>
''',
      'src/main.jsx': '''import React from 'react';
import ReactDOM from 'react-dom/client';
import App from './App.jsx';
import './index.css';

ReactDOM.createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>,
);
''',
      'src/App.jsx': '''import { useState } from 'react';

export default function App() {
  const [count, setCount] = useState(0);
  return (
    <main>
      <h1>{{name}}</h1>
      <button onClick={() => setCount((c) => c + 1)}>Compteur : {count}</button>
    </main>
  );
}
''',
      'src/index.css': '''body {
  font-family: system-ui, sans-serif;
  display: grid;
  place-items: center;
  min-height: 100vh;
  margin: 0;
}
''',
      'README.md': '# {{name}}\n\n```sh\nnpm install\nnpm run dev\n```\n',
      '.gitignore': _nodeGitignore,
    },
  ),
  ProjectTemplate(
    id: 'web',
    name: 'HTML · CSS · JS',
    description: 'Site statique',
    iconFile: 'index.html',
    entry: 'index.html',
    files: {
      'index.html': '''<!doctype html>
<html lang="fr">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{{name}}</title>
  <link rel="stylesheet" href="style.css">
</head>
<body>
  <h1>{{name}}</h1>
  <button id="btn">Cliquez-moi</button>
  <script src="script.js"></script>
</body>
</html>
''',
      'style.css': '''body {
  font-family: system-ui, sans-serif;
  max-width: 40rem;
  margin: 3rem auto;
  padding: 0 1rem;
}
''',
      'script.js': '''const btn = document.getElementById('btn');
let clicks = 0;
btn.addEventListener('click', () => {
  clicks += 1;
  btn.textContent = `Cliqué \${clicks} fois`;
});
''',
    },
  ),
  ProjectTemplate(
    id: 'flutter',
    name: 'Flutter',
    description: 'Application mobile Flutter',
    iconFile: 'pubspec.yaml',
    entry: 'lib/main.dart',
    files: {
      'pubspec.yaml': '''name: {{pkg}}
description: Application Flutter créée avec MobCode.
publish_to: none
version: 1.0.0+1

environment:
  sdk: ^3.5.0

dependencies:
  flutter:
    sdk: flutter

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^4.0.0

flutter:
  uses-material-design: true
''',
      'lib/main.dart': '''import 'package:flutter/material.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '{{name}}',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const CounterPage(),
    );
  }
}

class CounterPage extends StatefulWidget {
  const CounterPage({super.key});

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('{{name}}')),
      body: Center(child: Text('\$_count', style: Theme.of(context).textTheme.displayMedium)),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _count++),
        child: const Icon(Icons.add),
      ),
    );
  }
}
''',
      'analysis_options.yaml': 'include: package:flutter_lints/flutter.yaml\n',
      '.gitignore': '.dart_tool/\nbuild/\n.packages\n',
    },
  ),
  ProjectTemplate(
    id: 'go',
    name: 'Go',
    description: 'Module Go + serveur HTTP',
    iconFile: 'main.go',
    entry: 'main.go',
    files: {
      'go.mod': 'module {{pkg}}\n\ngo 1.22\n',
      'main.go': '''package main

import (
	"fmt"
	"log"
	"net/http"
)

func main() {
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintln(w, "Bonjour depuis {{name}}")
	})
	log.Println("Serveur sur http://localhost:8080")
	log.Fatal(http.ListenAndServe(":8080", nil))
}
''',
    },
  ),
  ProjectTemplate(
    id: 'rust',
    name: 'Rust',
    description: 'Crate binaire Cargo',
    iconFile: 'main.rs',
    entry: 'src/main.rs',
    files: {
      'Cargo.toml': '[package]\nname = "{{pkg}}"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n',
      'src/main.rs': '''fn main() {
    println!("Bonjour depuis {{name}} !");
}

#[cfg(test)]
mod tests {
    #[test]
    fn it_works() {
        assert_eq!(2 + 2, 4);
    }
}
''',
      '.gitignore': '/target\n',
    },
  ),
  ProjectTemplate(
    id: 'cmake-cpp',
    name: 'C++ · CMake',
    description: 'Bibliothèque + exécutable + tests CTest',
    iconFile: 'CMakeLists.txt',
    entry: 'src/main.cpp',
    files: {
      'CMakeLists.txt': '''cmake_minimum_required(VERSION 3.20)
project({{pkg}} LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

add_library(core src/greeter.cpp)
target_include_directories(core PUBLIC include)
target_compile_options(core PRIVATE -Wall -Wextra -Wpedantic)

add_executable({{pkg}} src/main.cpp)
target_link_libraries({{pkg}} PRIVATE core)

enable_testing()
add_executable(core_test tests/greeter_test.cpp)
target_link_libraries(core_test PRIVATE core)
add_test(NAME core_test COMMAND core_test)
''',
      'include/greeter.hpp': '''#pragma once
#include <string>

namespace app {
std::string greet(const std::string& name);
}
''',
      'src/greeter.cpp': '''#include "greeter.hpp"

namespace app {
std::string greet(const std::string& name) { return "Bonjour, " + name + " !"; }
}  // namespace app
''',
      'src/main.cpp': '''#include <iostream>

#include "greeter.hpp"

int main() {
  std::cout << app::greet("{{name}}") << '\\n';
  return 0;
}
''',
      'tests/greeter_test.cpp': '''#include <cassert>
#include <iostream>

#include "greeter.hpp"

int main() {
  assert(app::greet("Ada") == "Bonjour, Ada !");
  std::cout << "ok\\n";
  return 0;
}
''',
      '.clang-format': 'BasedOnStyle: Google\nColumnLimit: 110\n',
      '.gitignore': 'build/\nbuild-release/\ncompile_commands.json\n',
      'README.md': '# {{name}}\n\nRun → CMake : Configurer, Compiler, Tests (CTest).\n',
    },
  ),
  ProjectTemplate(
    id: 'java-maven',
    name: 'Java · Maven',
    description: 'Application Java 21 + JUnit 5',
    iconFile: 'App.java',
    entry: 'src/main/java/app/App.java',
    files: {
      'pom.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0"
         xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
         xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
  <groupId>app</groupId>
  <artifactId>{{pkg}}</artifactId>
  <version>1.0.0</version>
  <properties>
    <maven.compiler.release>21</maven.compiler.release>
    <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
  </properties>
  <dependencies>
    <dependency>
      <groupId>org.junit.jupiter</groupId>
      <artifactId>junit-jupiter</artifactId>
      <version>5.11.0</version>
      <scope>test</scope>
    </dependency>
  </dependencies>
  <build>
    <plugins>
      <plugin>
        <artifactId>maven-surefire-plugin</artifactId>
        <version>3.5.0</version>
      </plugin>
    </plugins>
  </build>
</project>
''',
      'src/main/java/app/App.java': '''package app;

public final class App {
  public static String greet(String name) {
    return "Bonjour, " + name + " !";
  }

  public static void main(String[] args) {
    System.out.println(greet("{{name}}"));
  }
}
''',
      'src/test/java/app/AppTest.java': '''package app;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class AppTest {
  @Test
  void greets() {
    assertEquals("Bonjour, Ada !", App.greet("Ada"));
  }
}
''',
      '.gitignore': 'target/\n',
    },
  ),
  ProjectTemplate(
    id: 'ts-node',
    name: 'TypeScript · Node',
    description: 'TS strict + Vitest + ESLint',
    iconFile: 'index.ts',
    entry: 'src/index.ts',
    files: {
      'package.json': '''{
  "name": "{{pkg}}",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "start": "tsx src/index.ts",
    "dev": "tsx watch src/index.ts",
    "build": "tsc",
    "test": "vitest run",
    "lint": "eslint ."
  },
  "devDependencies": {
    "@types/node": "^22.0.0",
    "eslint": "^9.9.0",
    "tsx": "^4.19.0",
    "typescript": "^5.6.0",
    "typescript-eslint": "^8.5.0",
    "vitest": "^2.1.0"
  }
}
''',
      'tsconfig.json': '''{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "outDir": "dist",
    "rootDir": "src",
    "skipLibCheck": true
  },
  "include": ["src"]
}
''',
      'eslint.config.js': '''import tseslint from 'typescript-eslint';

export default tseslint.config(...tseslint.configs.recommended);
''',
      'src/index.ts': '''export function greet(name: string): string {
  return `Bonjour, \${name} !`;
}

console.log(greet('{{name}}'));
''',
      'src/index.test.ts': '''import { describe, expect, it } from 'vitest';
import { greet } from './index.js';

describe('greet', () => {
  it('salue', () => expect(greet('Ada')).toBe('Bonjour, Ada !'));
});
''',
      '.gitignore': 'node_modules/\ndist/\n',
    },
  ),
  ProjectTemplate(
    id: 'django',
    name: 'Django',
    description: 'Projet web Python Django',
    iconFile: 'manage.py',
    entry: 'core/views.py',
    files: {
      'requirements.txt': 'django>=5.1\n',
      'manage.py': '''#!/usr/bin/env python3
import os
import sys

if __name__ == "__main__":
    os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")
    from django.core.management import execute_from_command_line

    execute_from_command_line(sys.argv)
''',
      'config/__init__.py': '',
      'config/settings.py': '''from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
SECRET_KEY = "dev-only-change-me"
DEBUG = True
ALLOWED_HOSTS = ["*"]
INSTALLED_APPS = ["django.contrib.contenttypes", "django.contrib.staticfiles", "core"]
ROOT_URLCONF = "config.urls"
TEMPLATES = [{"BACKEND": "django.template.backends.django.DjangoTemplates", "DIRS": [], "APP_DIRS": True}]
DATABASES = {"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": BASE_DIR / "db.sqlite3"}}
STATIC_URL = "static/"
''',
      'config/urls.py': '''from django.urls import path

from core import views

urlpatterns = [path("", views.home)]
''',
      'core/__init__.py': '',
      'core/views.py': '''from django.http import HttpResponse


def home(request):
    return HttpResponse("<h1>{{name}}</h1><p>Bonjour depuis Django.</p>")
''',
      '.gitignore': '__pycache__/\n.venv/\ndb.sqlite3\n',
    },
  ),
  ProjectTemplate(
    id: 'godot',
    name: 'Godot 4',
    description: 'Jeu 2D GDScript (scène + joueur)',
    iconFile: 'project.godot',
    entry: 'scripts/player.gd',
    files: {
      'project.godot': '''; Engine configuration file.
config_version=5

[application]

config/name="{{name}}"
run/main_scene="res://scenes/main.tscn"
config/features=PackedStringArray("4.3", "GL Compatibility")

[display]

window/size/viewport_width=720
window/size/viewport_height=1280
window/handheld/orientation=1

[rendering]

renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
''',
      'scenes/main.tscn': '''[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://scripts/player.gd" id="1"]

[sub_resource type="RectangleShape2D" id="shape"]
size = Vector2(64, 64)

[node name="Main" type="Node2D"]

[node name="Player" type="CharacterBody2D" parent="."]
position = Vector2(360, 640)
script = ExtResource("1")

[node name="Body" type="ColorRect" parent="Player"]
offset_left = -32.0
offset_top = -32.0
offset_right = 32.0
offset_bottom = 32.0
color = Color(0.21, 0.45, 0.94, 1)

[node name="Collision" type="CollisionShape2D" parent="Player"]
shape = SubResource("shape")
''',
      'scripts/player.gd': '''extends CharacterBody2D
## Joueur contrôlé au clavier (flèches) ou au doigt (touchez l'écran).

@export var speed := 420.0

var _target: Vector2


func _ready() -> void:
	_target = global_position


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed:
		_target = event.position


func _physics_process(_delta: float) -> void:
	var direction := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if direction != Vector2.ZERO:
		_target = global_position
		velocity = direction * speed
	else:
		var to_target := _target - global_position
		velocity = to_target.limit_length(speed) if to_target.length() > 4.0 else Vector2.ZERO
	move_and_slide()
''',
      'export_presets.cfg': '''[preset.0]

name="Web"
platform="Web"
runnable=true
export_path="build/web/index.html"

[preset.0.options]

variant/thread_support=false
''',
      '.gitignore': '.godot/\nbuild/\n',
      'README.md':
          '# {{name}}\n\nJeu Godot 4. Run → Godot : gdlint/gdformat sur le téléphone ; '
          'import, export Web (jouable dans l\'aperçu) et APK sur l\'hôte où Godot est installé.\n',
    },
  ),
  ProjectTemplate(
    id: 'claude-agent',
    name: 'Agent IA (Claude API)',
    description: 'Agent Python avec outils (lire, lister, chercher dans le projet)',
    iconFile: 'agent.py',
    entry: 'main.py',
    files: {
      'main.py': r"""'''{{name}} — agent Claude minimal avec appel d'outils.

Clé : export ANTHROPIC_API_KEY=... (ou .mobcode/env). Modèle : MODEL (défaut ci-dessous).
'''

import json
import os
import pathlib
import sys

import anthropic

MODEL = os.environ.get("MODEL", "claude-sonnet-5-5")
ROOT = pathlib.Path(".").resolve()

TOOLS = [
    {
        "name": "list_files",
        "description": "Liste les fichiers d'un dossier du projet (chemin relatif).",
        "input_schema": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]},
    },
    {
        "name": "read_file",
        "description": "Lit un fichier texte du projet (chemin relatif).",
        "input_schema": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]},
    },
]


def safe(path: str) -> pathlib.Path:
    p = (ROOT / path).resolve()
    if ROOT not in p.parents and p != ROOT:
        raise ValueError("chemin hors du projet")
    return p


def run_tool(name: str, args: dict) -> str:
    try:
        if name == "list_files":
            return "\n".join(sorted(str(p.relative_to(ROOT)) for p in safe(args["path"]).iterdir()))
        if name == "read_file":
            return safe(args["path"]).read_text(errors="replace")[:20000]
    except Exception as e:  # the model sees the error and can adapt
        return f"Erreur : {e}"
    return f"Outil inconnu : {name}"


def main() -> None:
    client = anthropic.Anthropic()
    question = " ".join(sys.argv[1:]) or "Décris ce projet en trois phrases."
    messages = [{"role": "user", "content": question}]
    while True:
        reply = client.messages.create(model=MODEL, max_tokens=2048, tools=TOOLS, messages=messages)
        messages.append({"role": "assistant", "content": reply.content})
        calls = [b for b in reply.content if b.type == "tool_use"]
        for b in reply.content:
            if b.type == "text":
                print(b.text)
        if reply.stop_reason != "tool_use":
            break
        results = []
        for c in calls:
            print(f"🔧 {c.name}({json.dumps(c.input, ensure_ascii=False)})")
            results.append({"type": "tool_result", "tool_use_id": c.id, "content": run_tool(c.name, c.input)})
        messages.append({"role": "user", "content": results})


if __name__ == "__main__":
    main()
""",
      'requirements.txt': 'anthropic>=0.40\npytest\n',
      'test_tools.py': r"""import main


def test_read_file_stays_in_project():
    assert "Erreur" in main.run_tool("read_file", {"path": "../../etc/passwd"})


def test_list_files():
    assert "main.py" in main.run_tool("list_files", {"path": "."})
""",
      'CLAUDE.md': '# {{name}}\n\nAgent Python (SDK `anthropic`). Lancer : `python main.py "question"`. Tests : `pytest`.\n'
          'Les outils ne doivent jamais lire hors du dossier du projet.\n',
      '.gitignore': _pyGitignore,
    },
  ),
  ProjectTemplate(
    id: 'mcp-server-ts',
    name: 'Serveur MCP (TypeScript)',
    description: 'Outils pour agents IA via le Model Context Protocol',
    iconFile: 'index.ts',
    entry: 'src/index.ts',
    files: {
      'package.json': '''{
  "name": "{{pkg}}",
  "version": "0.1.0",
  "type": "module",
  "bin": { "{{pkg}}": "build/index.js" },
  "scripts": {
    "build": "tsc",
    "start": "node build/index.js",
    "inspect": "npx @modelcontextprotocol/inspector node build/index.js"
  },
  "dependencies": {
    "@modelcontextprotocol/sdk": "^1.20.0",
    "zod": "^3.25.0"
  },
  "devDependencies": {
    "@types/node": "^22.0.0",
    "typescript": "^5.9.0"
  }
}
''',
      'tsconfig.json': '''{
  "compilerOptions": {
    "target": "ES2022",
    "module": "Node16",
    "moduleResolution": "Node16",
    "outDir": "build",
    "rootDir": "src",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true
  },
  "include": ["src"]
}
''',
      'src/index.ts': '''import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";

const server = new McpServer({ name: "{{pkg}}", version: "0.1.0" });

// Un outil = un nom, un schéma d'entrée, une fonction. L'agent décide quand l'appeler.
server.tool(
  "word_count",
  "Compte les mots et les lignes d'un texte",
  { text: z.string().describe("Texte à analyser") },
  async ({ text }) => {
    const words = text.trim().split(/\\s+/).filter(Boolean).length;
    const lines = text.split("\\n").length;
    return { content: [{ type: "text", text: `\${words} mots, \${lines} lignes` }] };
  },
);

await server.connect(new StdioServerTransport());
''',
      'README.md': '# {{name}}\n\nServeur MCP. `npm run build` puis ajoutez-le à Claude Code :\n\n'
          '```sh\nclaude mcp add {{pkg}} -- node build/index.js\n```\n',
      '.gitignore': '$_nodeGitignore' 'build/\n',
    },
  ),
  ProjectTemplate(
    id: 'phaser-game',
    name: 'Jeu web (Phaser)',
    description: 'Jeu 2D tactile jouable dans l\'aperçu du téléphone',
    iconFile: 'main.js',
    entry: 'src/main.js',
    files: {
      'package.json': '''{
  "name": "{{pkg}}",
  "private": true,
  "type": "module",
  "scripts": { "dev": "vite", "build": "vite build", "preview": "vite preview" },
  "dependencies": { "phaser": "^3.90.0" },
  "devDependencies": { "vite": "^7.0.0" }
}
''',
      'index.html': '''<!doctype html>
<html lang="fr">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no" />
    <title>{{name}}</title>
    <style>html,body{margin:0;height:100%;background:#111;overflow:hidden}</style>
  </head>
  <body>
    <script type="module" src="/src/main.js"></script>
  </body>
</html>
''',
      'src/main.js': '''import Phaser from "phaser";

// Attrapez les étoiles : touchez l'écran (ou flèches) pour déplacer le joueur.
class Play extends Phaser.Scene {
  create() {
    const { width, height } = this.scale;
    this.player = this.add.rectangle(width / 2, height - 80, 70, 24, 0x3574f0);
    this.physics.add.existing(this.player);
    this.player.body.setCollideWorldBounds(true);
    this.stars = this.physics.add.group();
    this.score = 0;
    this.label = this.add.text(16, 16, "Score : 0", { fontSize: "28px", color: "#fff" });
    this.time.addEvent({ delay: 700, loop: true, callback: () => this.spawn() });
    this.physics.add.overlap(this.player, this.stars, (_, star) => {
      star.destroy();
      this.label.setText(`Score : \${++this.score}`);
    });
    this.keys = this.input.keyboard.createCursorKeys();
  }

  spawn() {
    const x = Phaser.Math.Between(20, this.scale.width - 20);
    const star = this.add.circle(x, -10, 12, 0xffd54f);
    this.stars.add(star);
    star.body.setVelocityY(Phaser.Math.Between(180, 320));
  }

  update() {
    const p = this.input.activePointer;
    const body = this.player.body;
    if (p.isDown) body.setVelocityX((p.x - this.player.x) * 6);
    else if (this.keys.left.isDown) body.setVelocityX(-420);
    else if (this.keys.right.isDown) body.setVelocityX(420);
    else body.setVelocityX(0);
    this.stars.getChildren().forEach((s) => s.y > this.scale.height + 20 && s.destroy());
  }
}

new Phaser.Game({
  type: Phaser.AUTO,
  backgroundColor: "#16181d",
  scale: { mode: Phaser.Scale.RESIZE, width: window.innerWidth, height: window.innerHeight },
  physics: { default: "arcade" },
  scene: Play,
});
''',
      '.gitignore': _nodeGitignore,
    },
  ),
  ProjectTemplate(
    id: 'avr-blink',
    name: 'Embarqué AVR (C bare-metal)',
    description: 'Clignotement LED ATmega328P (Arduino Uno), compilé en .hex',
    iconFile: 'Makefile',
    entry: 'main.c',
    files: {
      'main.c': '''// {{name}} — LED de la broche 13 (PB5) d'un ATmega328P, sans bibliothèque Arduino.
#include <avr/io.h>
#include <util/delay.h>

int main(void) {
    DDRB |= _BV(DDB5); // PB5 en sortie
    for (;;) {
        PORTB ^= _BV(PORTB5);
        _delay_ms(500);
    }
}
''',
      'Makefile': r'''MCU    ?= atmega328p
F_CPU  ?= 16000000UL
PORT   ?= /dev/ttyUSB0
CFLAGS  = -mmcu=$(MCU) -DF_CPU=$(F_CPU) -Os -Wall -Wextra -std=c11

all: firmware.hex size

firmware.elf: main.c
	avr-gcc $(CFLAGS) -o $@ $^

firmware.hex: firmware.elf
	avr-objcopy -O ihex -R .eeprom $< $@

size: firmware.elf
	avr-size --format=berkeley $<

flash: firmware.hex
	avrdude -c arduino -p $(MCU) -P $(PORT) -b 115200 -U flash:w:$<

clean:
	rm -f firmware.elf firmware.hex

.PHONY: all size flash clean
''',
      'README.md': '# {{name}}\n\n`make` produit `firmware.hex` (avr-gcc sur le téléphone).\n'
          'Le flash USB n\'est pas accessible depuis Android : `make flash` sur un hôte SSH, '
          'ou copiez le .hex vers un outil de flash.\n',
      '.gitignore': '*.elf\n*.hex\n',
    },
  ),
  ProjectTemplate(
    id: 'mkdocs-docs',
    name: 'Documentation (MkDocs Material)',
    description: 'Site de documentation avec recherche et thème sombre',
    iconFile: 'README.md',
    entry: 'docs/index.md',
    files: {
      'mkdocs.yml': '''site_name: {{name}}
theme:
  name: material
  language: fr
  palette:
    - scheme: slate
      primary: indigo
  features: [navigation.instant, search.suggest, content.code.copy]
markdown_extensions: [admonition, tables, toc, pymdownx.superfences, pymdownx.tasklist]
nav:
  - Accueil: index.md
  - Guide: guide.md
''',
      'docs/index.md': '# {{name}}\n\nBienvenue ! Lancez **mkdocs serve** puis ouvrez l\'aperçu.\n\n'
          '!!! tip "Astuce"\n    Chaque fichier de `docs/` devient une page.\n',
      'docs/guide.md': '# Guide\n\n## Installation\n\n```sh\npip install {{pkg}}\n```\n\n## Tâches\n\n- [x] Écrire l\'accueil\n- [ ] Documenter l\'API\n',
      '.gitignore': 'site/\n',
    },
  ),
  ProjectTemplate(
    id: 'php-web',
    name: 'PHP (web + tests)',
    description: 'Page web PHP 8.5, classes PSR-4, PHPUnit, aperçu sur le téléphone',
    iconFile: 'index.php',
    entry: 'public/index.php',
    files: {
      'composer.json': '''{
  "name": "mobcode/{{pkg}}",
  "type": "project",
  "require": { "php": ">=8.3" },
  "require-dev": { "phpunit/phpunit": "^12.0" },
  "autoload": { "psr-4": { "App\\\\": "src/" } },
  "autoload-dev": { "psr-4": { "Tests\\\\": "tests/" } },
  "scripts": { "test": "phpunit --colors=always" }
}
''',
      'public/index.php': r'''<?php
declare(strict_types=1);

require __DIR__ . '/../vendor/autoload.php';

use App\Greeter;

$name = trim($_GET['name'] ?? '');
$greeter = new Greeter();
?>
<!doctype html>
<html lang="fr">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{{name}}</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 560px; margin: 40px auto; padding: 0 16px; }
    input, button { font-size: 16px; padding: 8px 12px; }
  </style>
</head>
<body>
  <h1><?= htmlspecialchars($greeter->greet($name ?: 'monde')) ?></h1>
  <form>
    <input name="name" placeholder="Votre nom" value="<?= htmlspecialchars($name) ?>">
    <button>Saluer</button>
  </form>
  <p>PHP <?= PHP_VERSION ?></p>
</body>
</html>
''',
      'src/Greeter.php': r'''<?php
declare(strict_types=1);

namespace App;

final class Greeter
{
    public function greet(string $name): string
    {
        return sprintf('Bonjour, %s !', $name);
    }
}
''',
      'tests/GreeterTest.php': r'''<?php
declare(strict_types=1);

namespace Tests;

use App\Greeter;
use PHPUnit\Framework\TestCase;

final class GreeterTest extends TestCase
{
    public function testGreet(): void
    {
        self::assertSame('Bonjour, Ada !', (new Greeter())->greet('Ada'));
    }
}
''',
      'phpunit.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<phpunit bootstrap="vendor/autoload.php" colors="true">
  <testsuites>
    <testsuite name="unit"><directory>tests</directory></testsuite>
  </testsuites>
</phpunit>
''',
      '.gitignore': 'vendor/\n.phpunit.cache/\n',
    },
  ),
];
