//! Test-only ABI. Never compiled by local-product or copy-product alone.
use std::{cell::Cell, ffi::c_void};
use vault_storage::acceptance_probe::{self as storage_probe, Stage};
type Callback = unsafe extern "C" fn(*mut c_void, u32);
#[derive(Clone, Copy)]
struct Registration {
    stage: u32,
    callback: Callback,
    context: *mut c_void,
    fired: bool,
}
thread_local! {
    static REGISTRATION: Cell<Option<Registration>> = const { Cell::new(None) };
}
fn stage_id(stage: Stage) -> u32 {
    match stage {
        Stage::PartialTemp => 0,
        Stage::TempSynced => 1,
        Stage::BackupSynced => 2,
        Stage::IntentSynced => 3,
        Stage::BeforePublish => 4,
        Stage::Published => 5,
        Stage::DirectorySynced => 6,
        Stage::Cleaned => 7,
    }
}
fn observe(name: &str, stage: Stage) {
    if name != "vault.kdbx" {
        return;
    }
    let stage = stage_id(stage);
    let callback = REGISTRATION.with(|slot| {
        let mut registration = slot.get()?;
        if registration.fired || registration.stage != stage {
            return None;
        }
        registration.fired = true;
        slot.set(Some(registration));
        Some(registration)
    });
    if let Some(registration) = callback {
        // Caller retains context until disarm; same OS thread, synchronous call.
        unsafe { (registration.callback)(registration.context, stage) };
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_acceptance_probe_abi_version() -> u32 {
    1
}
/// # Safety
/// Callback/context must remain valid on this thread until disarm. No Core reentry.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_acceptance_probe_arm(
    stage: u32,
    callback: Option<Callback>,
    context: *mut c_void,
) -> u32 {
    super::guard(|| {
        let callback = callback.ok_or(super::Status::InvalidArgument)?;
        if stage > 7 || context.is_null() {
            return Err(super::Status::InvalidArgument);
        }
        REGISTRATION.with(|slot| {
            if slot.get().is_some() {
                return Err(super::Status::Conflict);
            }
            slot.set(Some(Registration {
                stage,
                callback,
                context,
                fired: false,
            }));
            storage_probe::set_observer(Some(observe));
            Ok(())
        })
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_acceptance_probe_disarm() -> u32 {
    super::guard(|| {
        storage_probe::set_observer(None);
        REGISTRATION.with(|slot| slot.set(None));
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        fs,
        os::fd::AsFd,
        sync::atomic::{AtomicU32, Ordering},
    };
    use vault_application::storage::StorageProvider;
    use vault_storage::{
        authorized::AuthorizedFileState, authorized::NamespaceFence, authorized::NamespaceMutation,
    };
    struct Fence;
    impl NamespaceFence for Fence {
        fn check(&self) -> std::io::Result<()> {
            Ok(())
        }
        fn publish(&self, mutation: NamespaceMutation<'_>) -> std::io::Result<()> {
            mutation.execute()
        }
    }
    unsafe extern "C" fn count(context: *mut c_void, stage: u32) {
        let counter = unsafe { &*context.cast::<AtomicU32>() };
        counter.fetch_add(stage + 1, Ordering::SeqCst);
    }
    #[test]
    fn real_authorized_transactions_emit_all_eight_stages_once() {
        for stage in 0..8 {
            let work = tempfile::tempdir().unwrap();
            fs::write(work.path().join("vault.kdbx"), b"old").unwrap();
            let directory = fs::File::open(work.path()).unwrap();
            let file = AuthorizedFileState::new(directory.as_fd(), "vault.kdbx", &Fence).unwrap();
            let provider = file.bind(directory.as_fd(), &Fence).unwrap();
            let version = provider.read_snapshot("vault.kdbx").unwrap().version;
            let counter = AtomicU32::new(0);
            assert_eq!(
                unsafe {
                    kl_acceptance_probe_arm(
                        stage,
                        Some(count),
                        (&counter as *const AtomicU32).cast_mut().cast(),
                    )
                },
                0
            );
            provider
                .commit("vault.kdbx", b"new", Some(version))
                .unwrap();
            assert_eq!(counter.load(Ordering::SeqCst), stage + 1);
            assert_eq!(provider.read_snapshot("vault.kdbx").unwrap().bytes, b"new");
            assert_eq!(kl_acceptance_probe_disarm(), 0);
            storage_probe::notify("vault.kdbx", Stage::PartialTemp);
            assert_eq!(counter.load(Ordering::SeqCst), stage + 1);
        }
    }
    #[test]
    fn invalid_nested_other_file_and_cross_thread_registration_are_rejected_or_isolated() {
        let counter = AtomicU32::new(0);
        let context = (&counter as *const AtomicU32).cast_mut().cast();
        assert_eq!(
            unsafe { kl_acceptance_probe_arm(8, Some(count), context) },
            1
        );
        assert_eq!(unsafe { kl_acceptance_probe_arm(0, None, context) }, 1);
        assert_eq!(
            unsafe { kl_acceptance_probe_arm(0, Some(count), std::ptr::null_mut()) },
            1
        );
        assert_eq!(
            unsafe { kl_acceptance_probe_arm(0, Some(count), context) },
            0
        );
        assert_eq!(
            unsafe { kl_acceptance_probe_arm(0, Some(count), context) },
            10
        );
        storage_probe::notify("other.kdbx", Stage::PartialTemp);
        std::thread::spawn(|| {
            storage_probe::notify("vault.kdbx", Stage::PartialTemp);
            assert_eq!(kl_acceptance_probe_disarm(), 0);
        })
        .join()
        .unwrap();
        assert_eq!(counter.load(Ordering::SeqCst), 0);
        storage_probe::notify("vault.kdbx", Stage::PartialTemp);
        storage_probe::notify("vault.kdbx", Stage::PartialTemp);
        assert_eq!(counter.load(Ordering::SeqCst), 1);
        assert_eq!(kl_acceptance_probe_disarm(), 0);
        assert_eq!(kl_acceptance_probe_disarm(), 0);
    }
}
