//! MobCode core — the native heart of the mobile code editor.
//!
//! Everything that must stay fast on a phone with very large projects lives
//! here, behind a small C ABI consumed by the Flutter app through `dart:ffi`:
//!
//! - [`buffer`]: rope-based text buffer with undo/redo (O(log n) edits on
//!   multi-megabyte files).
//! - [`plugin`]: language / framework / deploy plugin manifests, registry,
//!   file-to-language resolution and project detection.
//! - [`task`]: build/run/test/deploy task resolution with variable expansion.
//! - [`search`]: project-wide search that honours `.gitignore`.
//! - [`ffi`]: the C ABI (JSON in, JSON out).

pub mod buffer;
pub mod ffi;
pub mod plugin;
pub mod search;
pub mod task;

#[derive(Debug, thiserror::Error)]
pub enum CoreError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("invalid JSON: {0}")]
    Json(#[from] serde_json::Error),
    #[error("invalid regex: {0}")]
    Regex(#[from] regex::Error),
    #[error("invalid plugin manifest {path}: {reason}")]
    Manifest { path: String, reason: String },
    #[error("{0}")]
    Invalid(String),
}

pub type Result<T> = std::result::Result<T, CoreError>;
