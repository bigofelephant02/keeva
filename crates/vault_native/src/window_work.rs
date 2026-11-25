//! Window work generation (design.md 4.1). In-flight platform work captures an
//! opaque token before an OS call and asks Rust afterwards whether it still
//! applies. Rust alone advances the generation (lock, departure) and binds the
//! token to the window host, so a published selection on a new host also
//! retires older work. The platform never stores or compares generations.

use std::collections::BTreeMap;
use std::sync::Mutex;

use crate::Status;

static GENERATIONS: Mutex<BTreeMap<u64, u64>> = Mutex::new(BTreeMap::new());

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

/// Retire every token issued for this host so far.
pub(crate) fn invalidate(host: u64) {
    if let Ok(mut generations) = GENERATIONS.lock() {
        let next = generations.get(&host).copied().unwrap_or(0).wrapping_add(1);
        generations.insert(host, next);
    }
}

pub(crate) fn forget(host: u64) {
    if let Ok(mut generations) = GENERATIONS.lock() {
        generations.remove(&host);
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
}
