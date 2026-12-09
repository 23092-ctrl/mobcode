//! C ABI consumed by the Flutter app (`dart:ffi`).
//!
//! Conventions:
//! - Strings in are NUL-terminated UTF-8; strings out are allocated here and
//!   MUST be released with [`mc_string_free`].
//! - Every string-returning call answers a JSON envelope:
//!   `{"ok":true,"value":...}` or `{"ok":false,"error":"..."}`.
//! - Panics never cross the boundary: they become `{"ok":false}` / -1.

use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;

use serde::Serialize;
use serde_json::json;

use crate::buffer::TextBuffer;
use crate::plugin::Registry;
use crate::search::{self, SearchOptions};
use crate::{CoreError, Result, task};

fn into_c(s: String) -> *mut c_char {
    // Interior NULs cannot be represented; replace rather than fail.
    CString::new(s.replace('\0', "\u{FFFD}"))
        .expect("no interior NUL")
        .into_raw()
}

fn envelope<T: Serialize>(f: impl FnOnce() -> Result<T>) -> *mut c_char {
    let out = match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => json!({ "ok": true, "value": v }),
        Ok(Err(e)) => json!({ "ok": false, "error": e.to_string() }),
        Err(_) => json!({ "ok": false, "error": "internal panic in mobcode_core" }),
    };
    into_c(out.to_string())
}

/// # Safety
/// `p` must be null or a valid NUL-terminated string.
unsafe fn arg<'a>(p: *const c_char, name: &str) -> Result<&'a str> {
    if p.is_null() {
        return Err(CoreError::Invalid(format!("{name} is null")));
    }
    unsafe { CStr::from_ptr(p) }
        .to_str()
        .map_err(|_| CoreError::Invalid(format!("{name} is not UTF-8")))
}

/// # Safety
/// `s` must come from this library (or be null).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn mc_version() -> *mut c_char {
    envelope(|| Ok(env!("CARGO_PKG_VERSION")))
}

// ---------------------------------------------------------------- buffer

/// # Safety
/// `text` must be a valid NUL-terminated UTF-8 string or null (empty buffer).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_new(text: *const c_char) -> *mut TextBuffer {
    let text = if text.is_null() {
        ""
    } else {
        unsafe { arg(text, "text") }.unwrap_or("")
    };
    Box::into_raw(Box::new(TextBuffer::from_text(text)))
}

/// # Safety
/// `b` must come from [`mc_buffer_new`] and not be used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_free(b: *mut TextBuffer) {
    if !b.is_null() {
        drop(unsafe { Box::from_raw(b) });
    }
}

/// Replace chars `[start, end)` with `text`. Returns the new version, or -1.
///
/// # Safety
/// `b` must be a live buffer; `text` a valid C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_replace(
    b: *mut TextBuffer,
    start: u64,
    end: u64,
    text: *const c_char,
) -> i64 {
    let Some(buf) = (unsafe { b.as_mut() }) else {
        return -1;
    };
    let Ok(text) = (unsafe { arg(text, "text") }) else {
        return -1;
    };
    catch_unwind(AssertUnwindSafe(|| {
        buf.replace(start as usize, end as usize, text)
            .map(|_| buf.version() as i64)
            .unwrap_or(-1)
    }))
    .unwrap_or(-1)
}

/// Undo (`redo == false`) or redo. Returns the cursor char position, or -1.
///
/// # Safety
/// `b` must be a live buffer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_history(b: *mut TextBuffer, redo: bool) -> i64 {
    let Some(buf) = (unsafe { b.as_mut() }) else {
        return -1;
    };
    let r = if redo { buf.redo() } else { buf.undo() };
    r.map(|p| p as i64).unwrap_or(-1)
}

/// # Safety
/// `b` must be a live buffer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_text(b: *const TextBuffer) -> *mut c_char {
    let buf = unsafe { b.as_ref() };
    envelope(|| {
        buf.map(|b| b.text())
            .ok_or_else(|| CoreError::Invalid("null buffer".into()))
    })
}

/// Lines `[start, end)` plus the total line count.
///
/// # Safety
/// `b` must be a live buffer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_buffer_lines(
    b: *const TextBuffer,
    start: u64,
    end: u64,
) -> *mut c_char {
    let buf = unsafe { b.as_ref() };
    envelope(|| {
        let b = buf.ok_or_else(|| CoreError::Invalid("null buffer".into()))?;
        Ok(json!({
            "total": b.len_lines(),
            "version": b.version(),
            "lines": b.lines(start as usize, end as usize),
        }))
    })
}

// ---------------------------------------------------------------- plugins

/// Load every plugin under `dir`. Returns null only if `dir` is unreadable.
///
/// # Safety
/// `dir` must be a valid C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_registry_load(dir: *const c_char) -> *mut Registry {
    let Ok(dir) = (unsafe { arg(dir, "dir") }) else {
        return std::ptr::null_mut();
    };
    let mut r = Registry::new();
    match r.load_dir(Path::new(dir)) {
        Ok(_) => Box::into_raw(Box::new(r)),
        Err(_) => std::ptr::null_mut(),
    }
}

/// # Safety
/// `r` must come from [`mc_registry_load`] and not be used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_registry_free(r: *mut Registry) {
    if !r.is_null() {
        drop(unsafe { Box::from_raw(r) });
    }
}

fn reg<'a>(r: *const Registry) -> Result<&'a Registry> {
    unsafe { r.as_ref() }.ok_or_else(|| CoreError::Invalid("null registry".into()))
}

/// All plugins + load errors.
///
/// # Safety
/// `r` must be a live registry.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_registry_list(r: *const Registry) -> *mut c_char {
    envelope(|| {
        let r = reg(r)?;
        Ok(json!({
            "plugins": r.all().collect::<Vec<_>>(),
            "errors": r.errors().iter().map(|(p, e)| json!({"path": p, "error": e})).collect::<Vec<_>>(),
        }))
    })
}

/// Language plugin id for a path (`value` is null when unknown).
///
/// # Safety
/// `r` live registry, `path` valid C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_registry_language_for(
    r: *const Registry,
    path: *const c_char,
) -> *mut c_char {
    envelope(|| {
        let path = unsafe { arg(path, "path") }?;
        Ok(reg(r)?.language_for(path).map(|p| p.id.clone()))
    })
}

/// Ids of plugins detected in a project root, frameworks first.
///
/// # Safety
/// `r` live registry, `root` valid C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_registry_detect(
    r: *const Registry,
    root: *const c_char,
) -> *mut c_char {
    envelope(|| {
        let root = unsafe { arg(root, "root") }?;
        Ok(reg(r)?
            .detect_project(Path::new(root))
            .into_iter()
            .map(|p| p.id.clone())
            .collect::<Vec<_>>())
    })
}

/// Resolve a task to a concrete command. `file` may be null.
///
/// # Safety
/// `r` live registry; other pointers valid C strings (`file` may be null).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_task_resolve(
    r: *const Registry,
    plugin_id: *const c_char,
    task_id: *const c_char,
    workspace: *const c_char,
    file: *const c_char,
) -> *mut c_char {
    envelope(|| {
        let r = reg(r)?;
        let pid = unsafe { arg(plugin_id, "plugin_id") }?;
        let tid = unsafe { arg(task_id, "task_id") }?;
        let ws = unsafe { arg(workspace, "workspace") }?;
        let file = if file.is_null() {
            None
        } else {
            Some(unsafe { arg(file, "file") }?)
        };
        let plugin = r
            .get(pid)
            .ok_or_else(|| CoreError::Invalid(format!("unknown plugin {pid:?}")))?;
        let t = plugin
            .tasks
            .iter()
            .find(|t| t.id == tid)
            .ok_or_else(|| CoreError::Invalid(format!("plugin {pid:?} has no task {tid:?}")))?;
        task::resolve(t, ws, file)
    })
}

// ---------------------------------------------------------------- search

/// # Safety
/// `root` and `opts_json` must be valid C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_search(root: *const c_char, opts_json: *const c_char) -> *mut c_char {
    envelope(|| {
        let root = unsafe { arg(root, "root") }?;
        let opts: SearchOptions = serde_json::from_str(unsafe { arg(opts_json, "opts") }?)?;
        search::search(Path::new(root), &opts)
    })
}

/// # Safety
/// `root` and `query` must be valid C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mc_find_files(
    root: *const c_char,
    query: *const c_char,
    limit: u32,
) -> *mut c_char {
    envelope(|| {
        let root = unsafe { arg(root, "root") }?;
        let q = unsafe { arg(query, "query") }?;
        Ok(search::find_files(Path::new(root), q, limit as usize))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn take(p: *mut c_char) -> serde_json::Value {
        let s = unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_owned();
        unsafe { mc_string_free(p) };
        serde_json::from_str(&s).unwrap()
    }

    #[test]
    fn buffer_roundtrip_through_ffi() {
        let init = CString::new("ab").unwrap();
        let b = unsafe { mc_buffer_new(init.as_ptr()) };
        let x = CString::new("X").unwrap();
        assert_eq!(unsafe { mc_buffer_replace(b, 1, 1, x.as_ptr()) }, 1);
        assert_eq!(take(unsafe { mc_buffer_text(b) })["value"], "aXb");
        assert_eq!(unsafe { mc_buffer_replace(b, 5, 9, x.as_ptr()) }, -1);
        assert_eq!(unsafe { mc_buffer_history(b, false) }, 1);
        let lines = take(unsafe { mc_buffer_lines(b, 0, 10) });
        assert_eq!(lines["value"]["lines"][0], "ab");
        unsafe { mc_buffer_free(b) };
    }

    #[test]
    fn errors_are_envelopes_not_crashes() {
        let v = take(unsafe { mc_registry_list(std::ptr::null()) });
        assert_eq!(v["ok"], false);
        let root = CString::new("/").unwrap();
        let bad = CString::new("{nope").unwrap();
        assert_eq!(
            take(unsafe { mc_search(root.as_ptr(), bad.as_ptr()) })["ok"],
            false
        );
        assert!(unsafe { mc_registry_load(std::ptr::null()) }.is_null());
    }
}
