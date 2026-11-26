//! Window work generation (design.md 4.1). In-flight platform work captures an
//! opaque token before an OS call and asks Rust afterwards whether it still
//! applies. Rust alone advances the generation (lock, departure) and binds the
//! token to the window host, so a published selection on a new host also
//! retires older work. The platform never stores or compares generations.

use std::collections::BTreeMap;
use std::sync::Mutex;

use crate::Status;

static GENERATIONS: Mutex<BTreeMap<u64, u64>> = Mutex::new(BTreeMap::new());
/// The one session a window presents. Rust records it; the platform asks.
static ACTIVE: Mutex<BTreeMap<u64, crate::KlSessionToken>> = Mutex::new(BTreeMap::new());

#[repr(C)]
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct KlWorkToken {
    host: u64,
    generation: u64,
}

fn current(host: u64) -> u64 {
    GENERATIONS
        .lock()
        .map(|g| g.get(&host).copied().unwrap_or(0))
        .unwrap_or(u64::MAX)
}

/// Retire every token issued for this host so far, and the presented session.
#[cfg(any(test, all(target_os = "macos", feature = "local-product")))]
pub(crate) fn invalidate(host: u64) {
    if let Ok(mut active) = ACTIVE.lock() {
        active.remove(&host);
    }
    if let Ok(mut generations) = GENERATIONS.lock() {
        let next = generations.get(&host).copied().unwrap_or(0).wrapping_add(1);
        generations.insert(host, next);
    }
}

pub(crate) fn forget(host: u64) {
    if let Ok(mut generations) = GENERATIONS.lock() {
        generations.remove(&host);
    }
    if let Ok(mut active) = ACTIVE.lock() {
        active.remove(&host);
    }
}

/// Record the session this window now presents. Rust validates the token.
#[unsafe(no_mangle)]
pub extern "C" fn kl_window_session_adopt(host: u64, token: crate::KlSessionToken) -> u32 {
    let mut revision = 0;
    let status = unsafe { crate::kl_session_revision(host, token, &mut revision) };
    if status != 0 {
        return status;
    }
    match ACTIVE.lock() {
        Ok(mut active) => {
            active.insert(host, token);
            Status::Ok as u32
        }
        Err(_) => Status::Internal as u32,
    }
}

/// Forget the presented session (hidden, locked or closed by the window).
#[unsafe(no_mangle)]
pub extern "C" fn kl_window_session_clear(host: u64) -> u32 {
    match ACTIVE.lock() {
        Ok(mut active) => {
            active.remove(&host);
            Status::Ok as u32
        }
        Err(_) => Status::Internal as u32,
    }
}

/// Ok if both opaque session tokens name the same session. Lets the platform
/// pair a request with a token Rust issued without reading token fields.
#[unsafe(no_mangle)]
pub extern "C" fn kl_session_token_same(a: crate::KlSessionToken, b: crate::KlSessionToken) -> u32 {
    if a.handle == b.handle && a.epoch == b.epoch {
        Status::Ok as u32
    } else {
        Status::StaleEpoch as u32
    }
}

/// Ok only if this token is the session the window currently presents.
#[unsafe(no_mangle)]
pub extern "C" fn kl_window_session_is(host: u64, token: crate::KlSessionToken) -> u32 {
    let presented = ACTIVE
        .lock()
        .ok()
        .and_then(|active| active.get(&host).copied());
    match presented {
        Some(t) if t.handle == token.handle && t.epoch == token.epoch => Status::Ok as u32,
        _ => Status::StaleEpoch as u32,
    }
}

/// # Safety
/// out_token must be writable and aligned.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_window_work_token(host: u64, out_token: *mut KlWorkToken) -> u32 {
    if out_token.is_null() {
        return Status::InvalidArgument as u32;
    }
    let token = KlWorkToken {
        host,
        generation: current(host),
    };
    unsafe { out_token.write(token) };
    Status::Ok as u32
}

/// Ok while the token belongs to this host and no invalidation happened since.
#[unsafe(no_mangle)]
pub extern "C" fn kl_window_work_current(host: u64, token: KlWorkToken) -> u32 {
    if token.host == host && token.generation == current(host) {
        Status::Ok as u32
    } else {
        Status::StaleEpoch as u32
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn token(host: u64) -> KlWorkToken {
        let mut t = KlWorkToken::default();
        assert_eq!(unsafe { kl_window_work_token(host, &mut t) }, 0);
        t
    }

    // Q1: work started before a lock never completes after it.
    #[test]
    fn invalidation_retires_earlier_work_only() {
        let host = 9_001;
        let before = token(host);
        assert_eq!(kl_window_work_current(host, before), 0);
        invalidate(host);
        assert_eq!(
            kl_window_work_current(host, before),
            Status::StaleEpoch as u32
        );
        let after = token(host);
        assert_eq!(kl_window_work_current(host, after), 0);
        forget(host);
    }

    // Q1: work from the previous window host does not apply to a new selection.
    #[test]
    fn token_from_another_host_is_stale() {
        let old = token(9_002);
        assert_eq!(
            kl_window_work_current(9_003, old),
            Status::StaleEpoch as u32
        );
        forget(9_002);
        forget(9_003);
    }

    // Q1: unrelated windows do not invalidate each other.
    #[test]
    fn hosts_are_independent() {
        let a = token(9_004);
        invalidate(9_005);
        assert_eq!(kl_window_work_current(9_004, a), 0);
        forget(9_004);
        forget(9_005);
    }

    fn session(handle: u64, epoch: u64) -> crate::KlSessionToken {
        crate::KlSessionToken { handle, epoch }
    }

    fn record(host: u64, token: crate::KlSessionToken) {
        ACTIVE.lock().unwrap().insert(host, token);
    }

    // Q1: a request names the presented session only while the window shows it.
    #[test]
    fn presented_session_identity_is_decided_by_rust() {
        let host = 9_010;
        record(host, session(4, 2));
        assert_eq!(kl_window_session_is(host, session(4, 2)), 0);
        assert_ne!(kl_window_session_is(host, session(4, 3)), 0, "older epoch");
        assert_ne!(
            kl_window_session_is(host, session(5, 2)),
            0,
            "other session"
        );
        assert_ne!(
            kl_window_session_is(9_011, session(4, 2)),
            0,
            "other window"
        );
        forget(host);
    }

    // Q1: lock or departure retires the presented session with in-flight work.
    #[test]
    fn invalidation_clears_presented_session() {
        let host = 9_012;
        record(host, session(1, 1));
        invalidate(host);
        assert_ne!(kl_window_session_is(host, session(1, 1)), 0);
        record(host, session(1, 2));
        assert_eq!(kl_window_session_clear(host), 0);
        assert_ne!(kl_window_session_is(host, session(1, 2)), 0);
        forget(host);
    }

    // Q1: Rust refuses to present a session it does not hold.
    #[test]
    fn adopting_an_unknown_session_fails() {
        assert_ne!(kl_window_session_adopt(9_013, session(77, 1)), 0);
        assert_ne!(kl_window_session_is(9_013, session(77, 1)), 0);
    }

    #[test]
    fn token_identity_is_decided_by_rust() {
        assert_eq!(kl_session_token_same(session(1, 2), session(1, 2)), 0);
        assert_ne!(kl_session_token_same(session(1, 2), session(1, 3)), 0);
        assert_ne!(kl_session_token_same(session(1, 2), session(2, 2)), 0);
    }
}
