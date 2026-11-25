//! Source-scoped native capability registration; no enrollment policy here.
use super::{callbacks::*, *};
use crate::{Status, guard, host};
use std::{
    collections::BTreeMap,
    sync::{
        Mutex, OnceLock, Weak,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
};
use vault_application::CoreHost;
use vault_domain::CoreError;
struct Slot {
    provider: Arc<CallbackProvider>,
    operations: Mutex<Vec<Weak<CallbackKeychain>>>,
    retired: AtomicBool,
    cancel_epoch: AtomicU64,
}
impl Slot {
    fn cancel(&self) {
        if self
            .cancel_epoch
            .fetch_update(Ordering::SeqCst, Ordering::SeqCst, |v| v.checked_add(1))
            .is_err()
        {
            self.retired.store(true, Ordering::SeqCst);
        }
        let active: Vec<_> = self
            .operations
            .lock()
            .map(|mut list| {
                list.retain(|op| op.strong_count() != 0);
                list.iter().filter_map(Weak::upgrade).collect()
            })
            .unwrap_or_default();
        for operation in active {
            operation.cancel();
        }
    }
}
type Slots = BTreeMap<(u64, u64), Arc<Slot>>;
static SLOTS: OnceLock<Mutex<Slots>> = OnceLock::new();
fn slots() -> &'static Mutex<Slots> {
    SLOTS.get_or_init(Mutex::default)
}
#[derive(Clone)]
struct Witness {
    host: Weak<CoreHost>,
    owner: u64,
    source: u64,
    generation: u64,
    epoch: u64,
}
impl Witness {
    fn capture(owner: u64, source: u64) -> Result<Self, CoreError> {
        let host = crate::hosts().get(owner)?;
        let state = host.host_snapshot()?;
        let observed = state
            .sources
            .iter()
            .find(|s| s.handle == source)
            .ok_or(CoreError::InvalidHandle)?;
        if !observed.has_snapshot || observed.read_pending {
            return Err(CoreError::Conflict);
        }
        Ok(Self {
            host: Arc::downgrade(&host),
            owner,
            source,
            generation: state.generation,
            epoch: observed.epoch,
        })
    }
    fn current(&self) -> bool {
        let Some(expected) = self.host.upgrade() else {
            return false;
        };
        crate::hosts()
            .get(self.owner)
            .ok()
            .is_some_and(|host| Arc::ptr_eq(&host, &expected))
            && expected.host_snapshot().ok().is_some_and(|state| {
                state.generation == self.generation
                    && state.sources.iter().any(|s| {
                        s.handle == self.source
                            && s.epoch == self.epoch
                            && s.has_snapshot
                            && !s.read_pending
                    })
            })
    }
}
pub struct SourceKeychain {
    operation: Arc<CallbackKeychain>,
    witness: Witness,
}
impl SourceKeychain {
    pub fn cancel(&self) {
        self.operation.cancel();
    }
}
impl ProtectedKeychain for SourceKeychain {
    fn publish_configuration_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        self.operation.publish_configuration_if_current(publish)
    }
    fn publish_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<vault_application::SessionToken, CoreError>,
    ) -> Result<vault_application::SessionToken, CoreError> {
        self.operation.publish_if_current(publish)
    }
    fn add(&self, locator: &[u8; 64], ownership: &[u8; 32], payload: &[u8]) -> KeychainAdd {
        if !self.witness.current() {
            return KeychainAdd::Cancelled;
        }
        self.operation.add(locator, ownership, payload)
    }
    fn with_value(
        &self,
        locator: &[u8; 64],
        ownership: &[u8; 32],
        visitor: &mut dyn FnMut(&[u8]),
    ) -> KeychainRead {
        if !self.witness.current() {
            return KeychainRead::Cancelled;
        }
        let result = self.operation.with_value(locator, ownership, &mut |bytes| {
            if self.witness.current() {
                visitor(bytes);
            }
        });
        if !self.witness.current() {
            KeychainRead::Cancelled
        } else {
            result
        }
    }
    fn delete_owned(&self, locator: &[u8; 64], ownership: &[u8; 32]) -> KeychainDelete {
        self.operation.delete_owned(locator, ownership)
    }
}
/// Trusted Rust coordinator obtains an isolated cancellable operation. This
/// returns an OS port only; Core still owns eligibility and exact publication.
pub fn operation(owner: u64, source: u64) -> Result<Arc<SourceKeychain>, CoreError> {
    let witness = Witness::capture(owner, source)?;
    let slot = slots()
        .lock()
        .map_err(|_| CoreError::Internal)?
        .get(&(owner, source))
        .cloned()
        .ok_or(CoreError::NotFound)?;
    let cancel_epoch = slot.cancel_epoch.load(Ordering::SeqCst);
    let operation = slot.provider.operation()?;
    let refused = {
        let mut active = slot.operations.lock().map_err(|_| CoreError::Internal)?;
        active.retain(|op| op.strong_count() != 0);
        if active.len() >= 64
            || slot.retired.load(Ordering::SeqCst)
            || slot.cancel_epoch.load(Ordering::SeqCst) != cancel_epoch
            || !witness.current()
        {
            true
        } else {
            active.push(Arc::downgrade(&operation));
            false
        }
    };
    if refused {
        operation.cancel();
        return Err(CoreError::StaleEpoch);
    }
    Ok(Arc::new(SourceKeychain { operation, witness }))
}
pub(crate) fn clear(owner: Option<u64>, source: Option<u64>, remove: bool) {
    let selected: Vec<_> = if let Ok(mut all) = slots().lock() {
        let selected: Vec<_> = all
            .iter()
            .filter(|((h, s), _)| owner.is_none_or(|o| o == *h) && source.is_none_or(|v| v == *s))
            .map(|(key, value)| (*key, value.clone()))
            .collect();
        if remove {
            for (key, slot) in &selected {
                slot.retired.store(true, Ordering::SeqCst);
                all.remove(key);
            }
        }
        selected.into_iter().map(|(_, slot)| slot).collect()
    } else {
        vec![]
    };
    for slot in selected {
        slot.cancel();
    }
}
/// # Safety
/// callbacks and its retained native context satisfy keeplune.h. The table is
/// copied; the caller may release its initial context ownership after return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_quick_platform_register(
    owner: u64,
    source: u64,
    callbacks: *const KlProtectedKeychainCallbacks,
) -> u32 {
    guard(|| unsafe { register_with(owner, source, callbacks, || Ok(())) })
}

/// Register native callbacks, then attach their Rust-side source resources.
/// Failed attachment retires only the slot created by this call.
pub(super) unsafe fn register_with(
    owner: u64,
    source: u64,
    callbacks: *const KlProtectedKeychainCallbacks,
    attach: impl FnOnce() -> Result<(), Status>,
) -> Result<(), Status> {
    if callbacks.is_null() {
        return Err(Status::InvalidArgument);
    }
    let active = host(owner)?;
    let source_exists = || {
        active.host_snapshot().map_err(Status::from)
            .map(|snapshot| snapshot.sources.iter().any(|value| value.handle == source))
    };
    if !source_exists()? {
        return Err(Status::InvalidHandle);
    }
    let provider = unsafe { CallbackProvider::new(callbacks.read()) }.map_err(Status::from)?;
    let slot = Arc::new(Slot {
        provider,
        operations: Mutex::default(),
        retired: AtomicBool::new(false),
        cancel_epoch: AtomicU64::new(0),
    });
    {
        let mut all = slots().lock().map_err(|_| Status::Internal)?;
        if all.contains_key(&(owner, source)) {
            return Err(Status::Conflict);
        }
        if all.len() >= 64 {
            return Err(Status::ResourceLimit);
        }
        all.insert((owner, source), slot.clone());
    }
    let result = (|| {
        if !crate::hosts().get(owner).ok().is_some_and(|host| Arc::ptr_eq(&host, &active))
            || !source_exists()?
        {
            return Err(Status::StaleEpoch);
        }
        attach()?;
        if slot.retired.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        Ok(())
    })();
    if result.is_err() {
        let removed = {
            let mut all = slots().lock().map_err(|_| Status::Internal)?;
            let key = (owner, source);
            if all.get(&key).is_some_and(|entry| Arc::ptr_eq(entry, &slot)) {
                slot.retired.store(true, Ordering::SeqCst);
                all.remove(&key)
            } else {
                None
            }
        };
        if let Some(removed) = removed {
            removed.cancel();
        }
    }
    result
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_quick_platform_unregister(owner: u64, source: u64) -> u32 {
    guard(|| {
        clear(Some(owner), Some(source), true);
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_quick_platform_cancel(owner: u64, source: u64) -> u32 {
    guard(|| {
        clear(Some(owner), Some(source), false);
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cleanup_capability_witness_does_not_keep_destroyed_host_alive() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let lifetime = Arc::downgrade(&host);
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, b"synthetic ciphertext only")
            .unwrap();
        let witness = Witness::capture(owner, source).unwrap();
        assert!(witness.current());
        assert_eq!(crate::kl_host_destroy(owner), 0);
        assert!(!witness.current());
        drop(host);
        assert!(lifetime.upgrade().is_none());
    }
}
