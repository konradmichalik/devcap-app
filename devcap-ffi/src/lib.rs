use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::Path;

use devcap_core::{discovery, git, model, period};
use rayon::prelude::*;

/// Scan repositories and return an envelope as a JSON string: `{"ok":true,"projects":[...]}`
/// on success, `{"ok":false,"error":"..."}` on failure, including a panic in the scan.
///
/// # Safety
/// - `path_ptr` must be a valid null-terminated UTF-8 string.
/// - `period_ptr` must be a valid null-terminated UTF-8 string.
/// - `author_ptr` may be null; if non-null it must be a valid null-terminated UTF-8 string.
/// - The caller must free the returned pointer with `devcap_free_string`.
#[no_mangle]
pub unsafe extern "C" fn devcap_scan(
    path_ptr: *const c_char,
    period_ptr: *const c_char,
    author_ptr: *const c_char,
) -> *mut c_char {
    let result = guarded(|| {
        let (path, period, author) = unsafe { read_args(path_ptr, period_ptr, author_ptr) }?;
        scan(path, period, author)
    });
    match CString::new(envelope(result)) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

unsafe fn read_arg<'a>(ptr: *const c_char, name: &str) -> Result<&'a str, String> {
    if ptr.is_null() {
        return Err(format!("{name} is missing"));
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| format!("{name} is not valid UTF-8"))
}

unsafe fn read_args<'a>(
    path_ptr: *const c_char,
    period_ptr: *const c_char,
    author_ptr: *const c_char,
) -> Result<(&'a str, &'a str, Option<String>), String> {
    let path = unsafe { read_arg(path_ptr, "path") }?;
    let period = unsafe { read_arg(period_ptr, "period") }?;
    let author = if author_ptr.is_null() {
        git::default_author()
    } else {
        match unsafe { CStr::from_ptr(author_ptr) }.to_str() {
            Ok(s) if !s.is_empty() => Some(s.to_string()),
            _ => git::default_author(),
        }
    };
    Ok((path, period, author))
}

fn scan(
    path: &str,
    period_str: &str,
    author: Option<String>,
) -> Result<Vec<model::ProjectLog>, String> {
    let period: period::Period = period_str
        .parse()
        .map_err(|_| format!("Unknown period: {period_str}"))?;

    let range = period.to_time_range();
    let repos = discovery::find_repos(Path::new(path));

    let mut projects: Vec<model::ProjectLog> = repos
        .par_iter()
        .filter_map(|repo| git::collect_project_log(repo, &range, author.as_deref(), true))
        .collect();

    projects.sort_by(|a, b| {
        let latest = |p: &model::ProjectLog| {
            p.branches
                .iter()
                .flat_map(|br| br.commits.first())
                .map(|c| c.time)
                .max()
        };
        latest(b).cmp(&latest(a))
    });

    Ok(projects)
}

/// A panic in devcap-core or rayon must not unwind across the C boundary. Relies on the
/// default `panic = "unwind"`, `panic = "abort"` in a profile would defeat it.
fn guarded<F>(scan: F) -> Result<Vec<model::ProjectLog>, String>
where
    F: FnOnce() -> Result<Vec<model::ProjectLog>, String>,
{
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(scan)).unwrap_or_else(|payload| {
        let detail = payload
            .downcast_ref::<&str>()
            .map(|s| s.to_string())
            .or_else(|| payload.downcast_ref::<String>().cloned())
            .unwrap_or_else(|| "unknown cause".to_string());
        Err(format!("The scan crashed: {detail}"))
    })
}

fn envelope(result: Result<Vec<model::ProjectLog>, String>) -> String {
    let failure = |error: String| serde_json::json!({ "ok": false, "error": error }).to_string();
    match result {
        Ok(projects) => match serde_json::to_string(&projects) {
            Ok(json) => format!(r#"{{"ok":true,"projects":{json}}}"#),
            Err(e) => failure(format!("The scan result could not be serialized: {e}")),
        },
        Err(error) => failure(error),
    }
}

/// Get the default git author name.
///
/// # Safety
/// The caller must free the returned pointer with `devcap_free_string`.
/// Returns null if no author is configured.
#[no_mangle]
pub extern "C" fn devcap_default_author() -> *mut c_char {
    match git::default_author() {
        Some(name) => match CString::new(name) {
            Ok(s) => s.into_raw(),
            Err(_) => std::ptr::null_mut(),
        },
        None => std::ptr::null_mut(),
    }
}

/// Free a string previously returned by `devcap_scan` or `devcap_default_author`.
///
/// # Safety
/// `ptr` must be a pointer previously returned by this library, or null.
#[no_mangle]
pub unsafe extern "C" fn devcap_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            drop(CString::from_raw(ptr));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn parse(json: &str) -> Value {
        serde_json::from_str(json).unwrap_or(Value::Null)
    }

    #[test]
    fn success_envelope_carries_the_projects() {
        let json = parse(&envelope(Ok(Vec::new())));

        assert_eq!(json["ok"], true);
        assert_eq!(json["projects"], serde_json::json!([]));
    }

    #[test]
    fn failure_envelope_carries_the_error() {
        let json = parse(&envelope(Err("boom".to_string())));

        assert_eq!(json["ok"], false);
        assert_eq!(json["error"], "boom");
    }

    #[test]
    fn unknown_period_is_an_error() {
        let result = scan("/tmp", "fortnight", None);

        assert_eq!(result.err(), Some("Unknown period: fortnight".to_string()));
    }

    #[test]
    fn panic_becomes_an_error_instead_of_unwinding() {
        let result = guarded(|| panic!("rayon exploded"));

        assert_eq!(
            result.err(),
            Some("The scan crashed: rayon exploded".to_string())
        );
    }

    #[test]
    fn null_arguments_are_reported() {
        let result = unsafe { read_args(std::ptr::null(), std::ptr::null(), std::ptr::null()) };

        assert_eq!(result.err(), Some("path is missing".to_string()));
    }

    #[test]
    fn ffi_entry_returns_an_error_envelope_for_a_bad_period() {
        let path = CString::new("/tmp").unwrap_or_default();
        let period = CString::new("fortnight").unwrap_or_default();

        let ptr = unsafe { devcap_scan(path.as_ptr(), period.as_ptr(), std::ptr::null()) };
        assert!(!ptr.is_null());
        let json = unsafe { CStr::from_ptr(ptr) }
            .to_string_lossy()
            .into_owned();
        unsafe { devcap_free_string(ptr) };

        assert_eq!(parse(&json)["ok"], false);
    }
}
