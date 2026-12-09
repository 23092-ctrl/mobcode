//! Plugin manifests and registry.
//!
//! A plugin is a declarative JSON manifest (`plugins/<id>/plugin.json`). There
//! are three kinds:
//!
//! - `language`: file extensions, highlighting grammar, comment syntax, an
//!   LSP server (completion, diagnostics, go-to-definition) and its install
//!   command, plus run/build/test tasks.
//! - `framework`: extends one or more languages; detected from project
//!   markers (`pubspec.yaml`, `next.config.js`, `manage.py`, ...) and brings
//!   framework-specific tasks (dev server, build, migrations...).
//! - `deploy`: deployment targets (git push, SSH/rsync, Docker, PaaS CLIs).
//!
//! Manifests are data, never code: the editor never executes anything from a
//! manifest without the user triggering the task.

use std::collections::BTreeMap;
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::{CoreError, Result};

/// Closed set of development domains (keeps the store's filters coherent).
pub const CATEGORIES: &[&str] = &[
    "general", "web", "mobile", "backend", "desktop", "data", "devops", "systems", "game", "database",
    "docs", "blockchain", "scripting", "tooling", "ai", "security", "embedded",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, PartialOrd, Ord)]
#[serde(rename_all = "lowercase")]
pub enum PluginKind {
    Language,
    Framework,
    /// Build systems, package managers, test runners, linters/formatters:
    /// what large projects are built with (CMake, Gradle, pnpm, Poetry…).
    Tool,
    Deploy,
}

/// A step that makes a project ready before its tasks run, e.g. install
/// dependencies when `node_modules` is missing or older than `package.json`.
/// `check` exits 0 when the project is ready; otherwise `run` runs first.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PrepareSpec {
    pub label: String,
    pub check: String,
    pub run: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommentSyntax {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub line: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub block: Option<(String, String)>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LspSpec {
    pub command: String,
    #[serde(default)]
    pub args: Vec<String>,
    /// Shell command that installs the server inside the dev environment.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub install: Option<String>,
    /// LSP `initializationOptions`; string values may use `${npmGlobalRoot}`
    /// (the global node_modules directory of the side running the server).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub init_options: Option<serde_json::Value>,
}

/// Where a task runs. `Auto` lets the app decide (local env if the toolchain
/// is installed and the project is small enough, remote otherwise).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RunTarget {
    #[default]
    Auto,
    Local,
    Remote,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TaskSpec {
    pub id: String,
    pub label: String,
    pub command: String,
    /// `file` tasks need an open file (`${file}`); `project` tasks run at the
    /// workspace root.
    #[serde(default = "default_scope")]
    pub scope: String,
    #[serde(default)]
    pub target: RunTarget,
    /// Long-running task (dev server, watcher) — the UI keeps a terminal open.
    #[serde(default)]
    pub background: bool,
}

fn default_scope() -> String {
    "project".into()
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PluginManifest {
    pub id: String,
    pub name: String,
    pub kind: PluginKind,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub description: String,
    /// Languages this plugin builds on (frameworks: `["dart"]`, ...).
    #[serde(default)]
    pub extends: Vec<String>,
    /// Development domains (web, mobile, backend, data, devops, ...), used
    /// by the extensions store to browse the catalog.
    #[serde(default)]
    pub categories: Vec<String>,
    #[serde(default)]
    pub extensions: Vec<String>,
    /// Exact file names (`Dockerfile`, `Makefile`, ...).
    #[serde(default)]
    pub filenames: Vec<String>,
    /// Project markers: a project containing any of these files is detected.
    /// `dir/` (trailing slash) matches a directory.
    #[serde(default)]
    pub detect: Vec<String>,
    /// Marker file must contain this text (e.g. `package.json` + `"next"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detect_contains: Option<String>,
    /// Highlighting grammar id understood by the UI highlighter.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub highlight: Option<String>,
    #[serde(default)]
    pub comment: CommentSyntax,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lsp: Option<LspSpec>,
    /// Packages to install in the local Linux environment (Alpine `apk`).
    #[serde(default)]
    pub packages: Vec<String>,
    #[serde(default)]
    pub tasks: Vec<TaskSpec>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub prepare: Vec<PrepareSpec>,
}

impl PluginManifest {
    pub fn parse(json: &str, origin: &str) -> Result<Self> {
        let m: PluginManifest = serde_json::from_str(json).map_err(|e| CoreError::Manifest {
            path: origin.to_string(),
            reason: e.to_string(),
        })?;
        m.validate(origin)?;
        Ok(m)
    }

    fn validate(&self, origin: &str) -> Result<()> {
        let bad = |reason: String| CoreError::Manifest {
            path: origin.to_string(),
            reason,
        };
        let id_ok = !self.id.is_empty()
            && self
                .id
                .chars()
                .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-');
        if !id_ok {
            return Err(bad(format!("id {:?} must be [a-z0-9-]+", self.id)));
        }
        if self.name.trim().is_empty() {
            return Err(bad("name is empty".into()));
        }
        if let Some(c) = self.categories.iter().find(|c| !CATEGORIES.contains(&c.as_str())) {
            return Err(bad(format!("unknown category {c:?}")));
        }
        if self.kind == PluginKind::Language
            && self.extensions.is_empty()
            && self.filenames.is_empty()
        {
            return Err(bad("a language plugin needs extensions or filenames".into()));
        }
        let mut seen = std::collections::HashSet::new();
        for t in &self.tasks {
            if !seen.insert(t.id.as_str()) {
                return Err(bad(format!("duplicate task id {:?}", t.id)));
            }
            if t.command.trim().is_empty() {
                return Err(bad(format!("task {:?} has an empty command", t.id)));
            }
            if t.scope != "file" && t.scope != "project" {
                return Err(bad(format!("task {:?}: scope must be file|project", t.id)));
            }
        }
        for p in &self.prepare {
            if p.label.trim().is_empty() || p.check.trim().is_empty() || p.run.trim().is_empty() {
                return Err(bad("prepare steps need label, check and run".into()));
            }
        }
        Ok(())
    }
}

#[derive(Debug, Default, Clone)]
pub struct Registry {
    plugins: BTreeMap<String, PluginManifest>,
    /// Manifests that failed to load: (origin, error). Reported, never fatal.
    errors: Vec<(String, String)>,
}

impl Registry {
    pub fn new() -> Self {
        Self::default()
    }

    /// Load every `*/plugin.json` under `dir`. Broken manifests are recorded in
    /// [`Registry::errors`] instead of aborting the whole load.
    pub fn load_dir(&mut self, dir: &Path) -> Result<usize> {
        let mut loaded = 0;
        let mut entries: Vec<_> = std::fs::read_dir(dir)?.filter_map(|e| e.ok()).collect();
        entries.sort_by_key(|e| e.file_name());
        for entry in entries {
            let manifest = entry.path().join("plugin.json");
            if !manifest.is_file() {
                continue;
            }
            let origin = manifest.display().to_string();
            match std::fs::read_to_string(&manifest)
                .map_err(CoreError::from)
                .and_then(|s| PluginManifest::parse(&s, &origin))
            {
                Ok(m) => {
                    self.add(m);
                    loaded += 1;
                }
                Err(e) => self.errors.push((origin, e.to_string())),
            }
        }
        Ok(loaded)
    }

    pub fn add(&mut self, m: PluginManifest) {
        self.plugins.insert(m.id.clone(), m);
    }

    pub fn get(&self, id: &str) -> Option<&PluginManifest> {
        self.plugins.get(id)
    }

    pub fn all(&self) -> impl Iterator<Item = &PluginManifest> {
        self.plugins.values()
    }

    pub fn len(&self) -> usize {
        self.plugins.len()
    }

    pub fn is_empty(&self) -> bool {
        self.plugins.is_empty()
    }

    pub fn errors(&self) -> &[(String, String)] {
        &self.errors
    }

    /// Language plugin for a file path: exact filename first, then the
    /// longest matching extension (`d.ts` beats `ts`).
    pub fn language_for(&self, path: &str) -> Option<&PluginManifest> {
        let name = Path::new(path).file_name()?.to_str()?;
        let langs = || {
            self.plugins
                .values()
                .filter(|p| p.kind == PluginKind::Language)
        };
        if let Some(p) = langs().find(|p| p.filenames.iter().any(|f| f == name)) {
            return Some(p);
        }
        let lower = name.to_ascii_lowercase();
        langs()
            .flat_map(|p| p.extensions.iter().map(move |e| (e, p)))
            .filter(|(e, _)| lower.ends_with(&format!(".{}", e.to_ascii_lowercase())))
            .max_by_key(|(e, _)| e.len())
            .map(|(_, p)| p)
    }

    /// Plugins whose project markers are present in `root` (frameworks and
    /// languages), sorted frameworks first so their tasks are offered first.
    pub fn detect_project(&self, root: &Path) -> Vec<&PluginManifest> {
        let mut found: Vec<&PluginManifest> = self
            .plugins
            .values()
            .filter(|p| p.kind != PluginKind::Deploy && !p.detect.is_empty())
            .filter(|p| {
                p.detect.iter().any(|marker| {
                    if let Some(dir) = marker.strip_suffix('/') {
                        return root.join(dir).is_dir();
                    }
                    if let Some(ext) = marker.strip_prefix("*.") {
                        return has_root_file_with_extension(root, ext);
                    }
                    let path = root.join(marker);
                    if !path.is_file() {
                        return false;
                    }
                    match &p.detect_contains {
                        None => true,
                        Some(needle) => std::fs::read_to_string(&path)
                            .map(|s| s.contains(needle.as_str()))
                            .unwrap_or(false),
                    }
                })
            })
            .collect();
        // Frameworks first (most specific tasks), then tools, then languages.
        let rank = |k: PluginKind| match k {
            PluginKind::Framework => 0,
            PluginKind::Tool => 1,
            _ => 2,
        };
        found.sort_by_key(|p| (rank(p.kind), p.id.clone()));
        found
    }
}

fn has_root_file_with_extension(root: &Path, ext: &str) -> bool {
    std::fs::read_dir(root).is_ok_and(|entries| {
        entries
            .filter_map(|e| e.ok())
            .any(|e| e.path().is_file() && e.path().extension().is_some_and(|x| x == ext))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lang(id: &str, exts: &[&str]) -> PluginManifest {
        PluginManifest::parse(
            &format!(
                r#"{{"id":"{id}","name":"{id}","kind":"language","extensions":{}}}"#,
                serde_json::to_string(exts).unwrap()
            ),
            "test",
        )
        .unwrap()
    }

    #[test]
    fn longest_extension_wins() {
        let mut r = Registry::new();
        r.add(lang("typescript", &["ts"]));
        r.add(lang("typescript-decl", &["d.ts"]));
        assert_eq!(
            r.language_for("src/index.d.ts").unwrap().id,
            "typescript-decl"
        );
        assert_eq!(r.language_for("a/b/App.TS").unwrap().id, "typescript");
        assert!(r.language_for("README").is_none());
    }

    #[test]
    fn filename_beats_extension() {
        let mut r = Registry::new();
        r.add(lang("text", &["txt"]));
        let docker = PluginManifest::parse(
            r#"{"id":"docker","name":"Docker","kind":"language","filenames":["Dockerfile"]}"#,
            "t",
        )
        .unwrap();
        r.add(docker);
        assert_eq!(r.language_for("/p/Dockerfile").unwrap().id, "docker");
    }

    #[test]
    fn invalid_manifests_are_rejected() {
        assert!(
            PluginManifest::parse(r#"{"id":"Bad Id","name":"x","kind":"deploy"}"#, "t").is_err()
        );
        assert!(PluginManifest::parse(r#"{"id":"x","name":"x","kind":"language"}"#, "t").is_err());
        let dup = r#"{"id":"x","name":"x","kind":"deploy","tasks":[
            {"id":"a","label":"a","command":"echo"},{"id":"a","label":"b","command":"echo"}]}"#;
        assert!(PluginManifest::parse(dup, "t").is_err());
    }

    #[test]
    fn load_dir_keeps_going_past_broken_manifests() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join("ok")).unwrap();
        std::fs::write(
            dir.path().join("ok/plugin.json"),
            r#"{"id":"ok","name":"Ok","kind":"language","extensions":["ok"]}"#,
        )
        .unwrap();
        std::fs::create_dir(dir.path().join("broken")).unwrap();
        std::fs::write(dir.path().join("broken/plugin.json"), "{not json").unwrap();
        let mut r = Registry::new();
        assert_eq!(r.load_dir(dir.path()).unwrap(), 1);
        assert_eq!(r.errors().len(), 1);
        assert!(r.get("ok").is_some());
    }

    #[test]
    fn prepare_steps_are_validated_and_tools_sort_between_frameworks_and_languages() {
        let bad = r#"{"id":"x","name":"x","kind":"tool","prepare":[{"label":"","check":"true","run":"x"}]}"#;
        assert!(PluginManifest::parse(bad, "t").is_err());
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("package.json"), r#"{"dependencies":{"next":"15"}}"#).unwrap();
        std::fs::write(dir.path().join("pnpm-lock.yaml"), "").unwrap();
        let mut r = Registry::new();
        for json in [
            r#"{"id":"javascript","name":"JS","kind":"language","extensions":["js"],"detect":["package.json"]}"#,
            r#"{"id":"pnpm","name":"pnpm","kind":"tool","detect":["pnpm-lock.yaml"],
                "prepare":[{"label":"pnpm install","check":"test -d node_modules","run":"pnpm install"}]}"#,
            r#"{"id":"nextjs","name":"Next","kind":"framework","detect":["package.json"],"detect_contains":"\"next\""}"#,
        ] {
            r.add(PluginManifest::parse(json, "t").unwrap());
        }
        let ids: Vec<_> = r.detect_project(dir.path()).iter().map(|p| p.id.as_str()).collect();
        assert_eq!(ids, ["nextjs", "pnpm", "javascript"]);
        assert_eq!(r.get("pnpm").unwrap().prepare[0].run, "pnpm install");
    }

    #[test]
    fn detect_by_extension_glob() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("Api.csproj"), "<Project/>").unwrap();
        let mut r = Registry::new();
        r.add(
            PluginManifest::parse(
                r#"{"id":"csharp","name":"C#","kind":"language","extensions":["cs"],"detect":["*.csproj"]}"#,
                "t",
            )
            .unwrap(),
        );
        assert_eq!(r.detect_project(dir.path()).len(), 1);
    }

    #[test]
    fn detect_project_with_markers_and_contains() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(
            dir.path().join("package.json"),
            r#"{"dependencies":{"next":"15"}}"#,
        )
        .unwrap();
        let mut r = Registry::new();
        r.add(
            PluginManifest::parse(
                r#"{"id":"node","name":"Node","kind":"language","extensions":["js"],"detect":["package.json"]}"#,
                "t",
            )
            .unwrap(),
        );
        r.add(
            PluginManifest::parse(
                r#"{"id":"nextjs","name":"Next","kind":"framework","detect":["package.json"],"detect_contains":"\"next\""}"#,
                "t",
            )
            .unwrap(),
        );
        r.add(
            PluginManifest::parse(
                r#"{"id":"vue","name":"Vue","kind":"framework","detect":["package.json"],"detect_contains":"\"vue\""}"#,
                "t",
            )
            .unwrap(),
        );
        let ids: Vec<_> = r
            .detect_project(dir.path())
            .iter()
            .map(|p| p.id.as_str())
            .collect();
        assert_eq!(ids, ["nextjs", "node"]);
    }
}

#[cfg(test)]
mod catalog_tests {
    use super::*;

    /// The shipped catalog must load with zero errors and every framework must
    /// extend a real language. Guards hand edits of plugins/*.json.
    #[test]
    fn bundled_catalog_is_valid() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../plugins");
        let mut r = Registry::new();
        let n = r.load_dir(&dir).unwrap();
        assert!(r.errors().is_empty(), "{:?}", r.errors());
        assert!(n >= 60, "only {n} plugins");
        for p in r.all() {
            for e in &p.extends {
                let base = r
                    .get(e)
                    .unwrap_or_else(|| panic!("{} extends unknown {e}", p.id));
                assert_eq!(
                    base.kind,
                    PluginKind::Language,
                    "{} extends non-language {e}",
                    p.id
                );
            }
            for t in &p.tasks {
                crate::task::resolve(t, "/w", Some("/w/src/a.x"))
                    .unwrap_or_else(|e| panic!("{}:{} does not resolve: {e}", p.id, t.id));
            }
        }
        assert_eq!(r.language_for("lib/main.dart").unwrap().id, "dart");
        assert_eq!(r.language_for("Dockerfile").unwrap().id, "dockerfile");
        assert_eq!(r.language_for("App.vue").unwrap().id, "vue-sfc");
    }
}
