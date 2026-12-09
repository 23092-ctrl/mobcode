//! Project-wide search and quick-open, honouring `.gitignore`.
//!
//! Bounded by design so that a huge monorepo cannot freeze the phone:
//! files above `max_file_bytes` and binary files are skipped, and the walk
//! stops once `max_results` matches are collected.

use std::io::Read;
use std::path::Path;

use ignore::WalkBuilder;
use regex::RegexBuilder;
use serde::{Deserialize, Serialize};

use crate::Result;

#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct SearchOptions {
    pub query: String,
    pub regex: bool,
    pub case_sensitive: bool,
    pub max_results: usize,
    pub max_file_bytes: u64,
}

impl Default for SearchOptions {
    fn default() -> Self {
        Self {
            query: String::new(),
            regex: false,
            case_sensitive: false,
            max_results: 500,
            max_file_bytes: 2 * 1024 * 1024,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SearchMatch {
    /// Path relative to the search root.
    pub path: String,
    /// 0-based line.
    pub line: usize,
    /// 0-based char column of the match start.
    pub col: usize,
    /// The matching line, trimmed to 200 chars.
    pub text: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct SearchResult {
    pub matches: Vec<SearchMatch>,
    /// True when `max_results` was hit (the UI says "results truncated").
    pub truncated: bool,
    pub files_scanned: usize,
}

fn walker(root: &Path) -> ignore::Walk {
    WalkBuilder::new(root)
        .hidden(true)
        .git_ignore(true)
        .git_global(false)
        .require_git(false)
        .filter_entry(|e| {
            let n = e.file_name().to_string_lossy();
            !matches!(
                n.as_ref(),
                ".git" | "node_modules" | "target" | "build" | ".dart_tool"
            )
        })
        .build()
}

fn read_text(path: &Path, max: u64) -> Option<String> {
    let meta = std::fs::metadata(path).ok()?;
    if meta.len() > max {
        return None;
    }
    let mut buf = Vec::with_capacity(meta.len() as usize);
    std::fs::File::open(path).ok()?.read_to_end(&mut buf).ok()?;
    if buf[..buf.len().min(8192)].contains(&0) {
        return None; // binary
    }
    String::from_utf8(buf).ok()
}

pub fn search(root: &Path, opts: &SearchOptions) -> Result<SearchResult> {
    let pattern = if opts.regex {
        opts.query.clone()
    } else {
        regex::escape(&opts.query)
    };
    let re = RegexBuilder::new(&pattern)
        .case_insensitive(!opts.case_sensitive)
        .size_limit(1 << 20)
        .build()?;
    let mut result = SearchResult {
        matches: Vec::new(),
        truncated: false,
        files_scanned: 0,
    };
    if opts.query.is_empty() {
        return Ok(result);
    }
    for entry in walker(root).filter_map(|e| e.ok()) {
        if !entry.file_type().is_some_and(|t| t.is_file()) {
            continue;
        }
        let Some(text) = read_text(entry.path(), opts.max_file_bytes) else {
            continue;
        };
        result.files_scanned += 1;
        let rel = entry
            .path()
            .strip_prefix(root)
            .unwrap_or(entry.path())
            .to_string_lossy()
            .replace('\\', "/");
        for (line_no, line) in text.lines().enumerate() {
            if let Some(m) = re.find(line) {
                if result.matches.len() >= opts.max_results {
                    result.truncated = true;
                    return Ok(result);
                }
                result.matches.push(SearchMatch {
                    path: rel.clone(),
                    line: line_no,
                    col: line[..m.start()].chars().count(),
                    text: line.chars().take(200).collect(),
                });
            }
        }
    }
    Ok(result)
}

/// Fuzzy subsequence score: higher is better, `None` if `query` is not a
/// subsequence of `candidate`. Rewards consecutive runs and matches right
/// after a separator (`/`, `_`, `-`, `.`), and prefers shorter paths.
pub fn fuzzy_score(query: &str, candidate: &str) -> Option<i64> {
    let q: Vec<char> = query
        .to_lowercase()
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect();
    if q.is_empty() {
        return Some(0);
    }
    let c: Vec<char> = candidate.to_lowercase().chars().collect();
    let (mut qi, mut score, mut run) = (0usize, 0i64, 0i64);
    let mut prev: Option<usize> = None;
    for (i, ch) in c.iter().enumerate() {
        if qi < q.len() && *ch == q[qi] {
            run = if prev == Some(i.wrapping_sub(1)) {
                run + 1
            } else {
                1
            };
            score += 10 * run;
            if i == 0 || matches!(c[i - 1], '/' | '_' | '-' | '.') {
                score += 15;
            }
            prev = Some(i);
            qi += 1;
        }
    }
    (qi == q.len()).then(|| score - c.len() as i64)
}

/// Quick-open: best `limit` files matching `query` (paths relative to root).
pub fn find_files(root: &Path, query: &str, limit: usize) -> Vec<String> {
    let mut scored: Vec<(i64, String)> = walker(root)
        .filter_map(|e| e.ok())
        .filter(|e| e.file_type().is_some_and(|t| t.is_file()))
        .filter_map(|e| {
            let rel = e
                .path()
                .strip_prefix(root)
                .ok()?
                .to_string_lossy()
                .replace('\\', "/");
            fuzzy_score(query, &rel).map(|s| (s, rel))
        })
        .collect();
    scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    scored.into_iter().take(limit).map(|(_, p)| p).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn project() -> tempfile::TempDir {
        let d = tempfile::tempdir().unwrap();
        let p = d.path();
        std::fs::create_dir_all(p.join("src/widgets")).unwrap();
        std::fs::create_dir_all(p.join("node_modules/lib")).unwrap();
        std::fs::write(
            p.join("src/main.rs"),
            "fn main() {\n    let Total = 1;\n}\n",
        )
        .unwrap();
        std::fs::write(
            p.join("src/widgets/button.dart"),
            "class Button {}\n// total\n",
        )
        .unwrap();
        std::fs::write(p.join("node_modules/lib/x.js"), "total").unwrap();
        std::fs::write(p.join("ignored.log"), "total").unwrap();
        std::fs::write(p.join(".gitignore"), "*.log\n").unwrap();
        std::fs::write(p.join("blob.bin"), b"total\0\0").unwrap();
        d
    }

    #[test]
    fn search_respects_ignores_and_skips_binaries() {
        let d = project();
        let r = search(
            d.path(),
            &SearchOptions {
                query: "total".into(),
                ..Default::default()
            },
        )
        .unwrap();
        let mut paths: Vec<_> = r.matches.iter().map(|m| m.path.as_str()).collect();
        paths.sort();
        assert_eq!(paths, ["src/main.rs", "src/widgets/button.dart"]);
        let m = r.matches.iter().find(|m| m.path == "src/main.rs").unwrap();
        assert_eq!((m.line, m.col), (1, 8));
    }

    #[test]
    fn case_sensitive_and_regex() {
        let d = project();
        let r = search(
            d.path(),
            &SearchOptions {
                query: "Total".into(),
                case_sensitive: true,
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(r.matches.len(), 1);
        let r = search(
            d.path(),
            &SearchOptions {
                query: r"class \w+".into(),
                regex: true,
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(r.matches[0].path, "src/widgets/button.dart");
        assert!(
            search(
                d.path(),
                &SearchOptions {
                    query: "(".into(),
                    regex: true,
                    ..Default::default()
                }
            )
            .is_err()
        );
    }

    #[test]
    fn results_are_bounded() {
        let d = tempfile::tempdir().unwrap();
        std::fs::write(d.path().join("a.txt"), "x\n".repeat(1000)).unwrap();
        let r = search(
            d.path(),
            &SearchOptions {
                query: "x".into(),
                max_results: 10,
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(r.matches.len(), 10);
        assert!(r.truncated);
    }

    #[test]
    fn fuzzy_finds_and_ranks() {
        assert!(fuzzy_score("mrs", "src/main.rs").is_some());
        assert!(fuzzy_score("zzz", "src/main.rs").is_none());
        assert!(fuzzy_score("main", "src/main.rs") > fuzzy_score("main", "src/my_app/internal.rs"));
        let d = project();
        assert_eq!(
            find_files(d.path(), "button", 5),
            ["src/widgets/button.dart"]
        );
    }
}
