//! Reopen a saved file grant without ever adopting a different logical vault.
use std::ffi::c_void;

// Numeric transport facts and OS operations are also declared in keeplune.h.
const OK: u32 = 0;
const INVALID: u32 = 1;
const STALE: u32 = 2;
const MISSING: u32 = 3;
const UNAVAILABLE: u32 = 4;
const CONFLICT: u32 = 5;
const OTHER: u32 = 6;
const RESOLVE: u32 = 1;
const RESOLVE_ALTERNATE: u32 = 2;
const LOOKUP: u32 = 3;
const IDENTIFY: u32 = 4;
const REFRESH: u32 = 5;
const REMEMBER: u32 = 6;

#[repr(C)]
#[derive(Default)]
pub struct GrantFacts {
    stale: bool,
    filename_matches: bool,
    identity: [u8; 32],
}

fn reopen(
    expected: &[u8; 32],
    alternate: bool,
    mut effect: impl FnMut(u32) -> Result<GrantFacts, u32>,
) -> Result<(), u32> {
    let primary = (|| {
        let read = effect(RESOLVE)?;
        if !read.filename_matches {
            return Err(STALE);
        }
        let observed = effect(if read.stale { LOOKUP } else { IDENTIFY })?;
        if observed.identity != *expected {
            return Err(CONFLICT);
        }
        if read.stale {
            effect(REFRESH)?;
        }
        Ok(read.stale)
    })();
    match primary {
        Ok(false) => return Ok(()),
        Ok(true) => (),
        Err(INVALID | STALE | MISSING | UNAVAILABLE) => {
            if !alternate {
                return Err(STALE);
            }
            let read = effect(RESOLVE_ALTERNATE)?;
            if !read.filename_matches || effect(IDENTIFY)?.identity != *expected {
                return Err(CONFLICT);
            }
        }
        Err(error) => return Err(error),
    }
    // A failed metadata publication may already have replaced the stored
    // grant. Do not attempt a second write using the old version.
    effect(REMEMBER)?;
    Ok(())
}

type IssueBookmark = unsafe extern "C" fn(*mut c_void, bool) -> u32;

/// # Safety
/// The callback and its context are borrowed synchronously. It must not unwind.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_issue_file_reference(
    writable_observed: bool,
    issue: Option<IssueBookmark>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(issue) = issue else { return INVALID };
        if writable_observed && unsafe { issue(context, true) } == OK {
            return OK;
        }
        unsafe { issue(context, false) }
    })
    .unwrap_or(OTHER)
}

type Effect = unsafe extern "C" fn(*mut c_void, u32, *mut GrantFacts) -> u32;

/// # Safety
/// expected points to 32 readable bytes for this synchronous call. The callback
/// must not unwind, retain pointers or write outside the facts structure.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_reopen_saved_reference(
    expected: *const [u8; 32],
    alternate: bool,
    effect: Option<Effect>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(expected) = (unsafe { expected.as_ref() }) else {
            return INVALID;
        };
        let Some(effect) = effect else { return INVALID };
        reopen(expected, alternate, |step| {
            let mut facts = GrantFacts::default();
            match unsafe { effect(context, step, &mut facts) } {
                OK => Ok(facts),
                error => Err(error),
            }
        })
        .err()
        .unwrap_or(OK)
    })
    .unwrap_or(OTHER)
}

fn refresh_after_save(
    expected: &[u8; 32],
    mut effect: impl FnMut(u32) -> Result<GrantFacts, u32>,
) -> Result<(), u32> {
    const READ_LOCATION: u32 = 7;
    if !effect(READ_LOCATION)?.filename_matches || effect(LOOKUP)?.identity != *expected {
        return Err(CONFLICT);
    }
    effect(REFRESH)?;
    let read = effect(RESOLVE)?;
    if read.stale || !read.filename_matches {
        return Err(STALE);
    }
    effect(REMEMBER)?;
    Ok(())
}

/// # Safety
/// Identical pointer and lifetime contract to kl_reopen_saved_reference.
/// REMEMBER must publish under the original save ticket's revision fence.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_refresh_saved_reference(
    expected: *const [u8; 32],
    effect: Option<Effect>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(expected) = (unsafe { expected.as_ref() }) else {
            return INVALID;
        };
        let Some(effect) = effect else {
            return INVALID;
        };
        refresh_after_save(expected, |step| {
            let mut facts = GrantFacts::default();
            match unsafe { effect(context, step, &mut facts) } {
                OK => Ok(facts),
                error => Err(error),
            }
        })
        .err()
        .unwrap_or(OK)
    })
    .unwrap_or(OTHER)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stale_grant_requires_the_existing_identity_and_cas_failure_is_final() {
        let expected = [9; 32];
        let mut calls = Vec::new();
        assert_eq!(
            reopen(&expected, true, |step| {
                calls.push(step);
                if step == REMEMBER {
                    return Err(UNAVAILABLE);
                }
                Ok(GrantFacts {
                    stale: true,
                    filename_matches: true,
                    identity: expected,
                })
            }),
            Err(UNAVAILABLE)
        );
        assert_eq!(calls, [RESOLVE, LOOKUP, REFRESH, REMEMBER]);
    }

    #[test]
    fn alternate_grant_for_another_vault_cannot_replace_the_original() {
        let mut calls = Vec::new();
        assert_eq!(
            reopen(&[9; 32], true, |step| {
                calls.push(step);
                if step == RESOLVE {
                    return Err(MISSING);
                }
                Ok(GrantFacts {
                    filename_matches: true,
                    ..Default::default()
                })
            }),
            Err(CONFLICT)
        );
        assert_eq!(calls, [RESOLVE, RESOLVE_ALTERNATE, IDENTIFY]);
    }
}
