//! Task resolution: turns a [`TaskSpec`] into a concrete shell command.
//!
//! Supported variables: `${workspace}`, `${file}`, `${fileRelative}`,
//! `${fileBasename}`, `${fileStem}`, `${fileDir}`. Every substituted value is
//! single-quoted for POSIX `sh`, so a file named `a; rm -rf ~.py` stays one
//! argument. Unknown variables are an error rather than an empty string.

use std::path::Path;

use serde::Serialize;

use crate::plugin::{RunTarget, TaskSpec};
use crate::{CoreError, Result};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ResolvedTask {
    pub id: String,
    pub label: String,
    pub command: String,
    pub cwd: String,
    pub target: RunTarget,
    pub background: bool,
}

/// Shell-owned variables: an uppercase first letter (env-var convention) or
/// any parameter-expansion operator. Lowercase plain names are editor
/// variables, so a typo like `${fiel}` is an error instead of an empty string.
fn is_shell_variable(name: &str) -> bool {
    name.starts_with(|c: char| c.is_ascii_uppercase() || c == '_')
        || name.contains(|c: char| !(c.is_ascii_alphanumeric()))
}

pub fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', r"'\''"))
}

pub fn resolve(task: &TaskSpec, workspace: &str, file: Option<&str>) -> Result<ResolvedTask> {
    if task.scope == "file" && file.is_none() {
        return Err(CoreError::Invalid(format!(
            "task {:?} needs an open file",
            task.id
        )));
    }
    let file_path = file.map(Path::new);
    let lookup = |name: &str| -> Result<String> {
        let need_file = || {
            file_path
                .ok_or_else(|| CoreError::Invalid(format!("${{{name}}} used without an open file")))
        };
        let s = |p: Option<&std::ffi::OsStr>| p.and_then(|x| x.to_str()).unwrap_or("").to_string();
        Ok(match name {
            "workspace" => workspace.to_string(),
            "file" => need_file()?.display().to_string(),
            "fileRelative" => {
                let f = need_file()?;
                f.strip_prefix(workspace).unwrap_or(f).display().to_string()
            }
            "fileBasename" => s(need_file()?.file_name()),
            "fileStem" => s(need_file()?.file_stem()),
            "fileDir" => need_file()?
                .parent()
                .map(|p| p.display().to_string())
                .unwrap_or_default(),
            other => {
                return Err(CoreError::Invalid(format!("unknown variable ${{{other}}}")));
            }
        })
    };

    let mut out = String::with_capacity(task.command.len());
    let mut rest = task.command.as_str();
    while let Some(start) = rest.find("${") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 2..];
        let end = after
            .find('}')
            .ok_or_else(|| CoreError::Invalid(format!("unclosed ${{ in {:?}", task.command)))?;
        let name = &after[..end];
        if is_shell_variable(name) {
            // `${PORT:-8080}`, `${HOME}`: left for the shell to expand.
            out.push_str(&rest[start..start + 2 + end + 1]);
        } else {
            out.push_str(&shell_quote(&lookup(name)?));
        }
        rest = &after[end + 1..];
    }
    out.push_str(rest);

    Ok(ResolvedTask {
        id: task.id.clone(),
        label: task.label.clone(),
        command: out,
        cwd: workspace.to_string(),
        target: task.target,
        background: task.background,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task(cmd: &str, scope: &str) -> TaskSpec {
        TaskSpec {
            id: "t".into(),
            label: "T".into(),
            command: cmd.into(),
            scope: scope.into(),
            target: RunTarget::Auto,
            background: false,
        }
    }

    #[test]
    fn expands_file_variables() {
        let r = resolve(
            &task(
                "gcc ${fileRelative} -o ${fileStem} && ./${fileStem}",
                "file",
            ),
            "/w",
            Some("/w/src/main.c"),
        )
        .unwrap();
        assert_eq!(r.command, "gcc 'src/main.c' -o 'main' && ./'main'");
        assert_eq!(r.cwd, "/w");
    }

    #[test]
    fn hostile_file_names_stay_one_argument() {
        let r = resolve(
            &task("python3 ${file}", "file"),
            "/w",
            Some("/w/a'; rm -rf ~.py"),
        )
        .unwrap();
        assert_eq!(r.command, r"python3 '/w/a'\''; rm -rf ~.py'");
    }

    #[test]
    fn file_task_without_file_is_an_error() {
        assert!(resolve(&task("python3 ${file}", "file"), "/w", None).is_err());
        assert!(resolve(&task("cat ${file}", "project"), "/w", None).is_err());
    }

    #[test]
    fn unknown_and_unclosed_variables_are_errors() {
        assert!(resolve(&task("echo ${nope}", "project"), "/w", None).is_err());
        assert!(resolve(&task("echo ${workspace", "project"), "/w", None).is_err());
    }

    #[test]
    fn shell_variables_are_left_to_the_shell() {
        let r = resolve(
            &task(
                "run -p ${PORT:-8080} --home ${HOME} ${workspace}",
                "project",
            ),
            "/w",
            None,
        )
        .unwrap();
        assert_eq!(r.command, "run -p ${PORT:-8080} --home ${HOME} '/w'");
        assert!(resolve(&task("echo ${fiel}", "project"), "/w", None).is_err());
    }

    #[test]
    fn plain_commands_pass_through() {
        let r = resolve(&task("cargo build --release", "project"), "/w", None).unwrap();
        assert_eq!(r.command, "cargo build --release");
    }
}
