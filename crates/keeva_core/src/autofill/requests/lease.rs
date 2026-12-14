use std::collections::HashMap;
use std::sync::{
    Arc, Weak,
    atomic::{AtomicBool, Ordering},
};

use keepass::db::EntryId;

use super::Vault;
use super::protocol::{Context, FieldSet, Intent};
use crate::autofill::matching::Target;

pub(super) const LIFETIME_MS: u64 = crate::autofill::protocol_constants::REQUEST_LIFETIME_MS;

// TOTP uses wall time. A backwards clock adjustment must not lengthen a grant.
#[derive(Clone)]
pub(crate) struct Lifetime {
    wall_start: u64,
    pub(crate) wall_end: u64,
    monotonic_start: u64,
    monotonic_end: u64,
    clock: Arc<dyn crate::Clock>,
}

impl Lifetime {
    pub(crate) fn new(now: u64, clock: Arc<dyn crate::Clock>) -> Self {
        let start = clock.monotonic_ms();
        Self {
            wall_start: now,
            wall_end: now.saturating_add(LIFETIME_MS),
            monotonic_start: start,
            monotonic_end: start.saturating_add(LIFETIME_MS),
            clock,
        }
    }

    // A released value cannot outlive its request, or the TOTP period in which
    // it was calculated. A wall-clock rollback cannot extend either deadline.
    pub(crate) fn for_release(&self, now: u64, until: u64) -> Self {
        let wall_end = self.wall_end.min(until);
        let start = self.clock.monotonic_ms();
        let monotonic_end = if self.valid(now) {
            self.monotonic_end
                .min(start.saturating_add(wall_end.saturating_sub(now)))
        } else {
            self.monotonic_start
        };
        Self {
            wall_start: self.wall_start.max(now),
            wall_end,
            monotonic_start: self.monotonic_start.max(start),
            monotonic_end,
            clock: Arc::clone(&self.clock),
        }
    }

    pub(crate) fn valid(&self, now: u64) -> bool {
        (self.wall_start..self.wall_end).contains(&now)
            && (self.monotonic_start..self.monotonic_end).contains(&self.clock.monotonic_ms())
    }
}

pub(super) struct Query {
    pub(super) id: String,
    pub(super) context: Context,
    pub(super) target: Target,
    pub(super) intent: Intent,
    pub(super) fields: FieldSet,
    pub(super) search: String,
    pub(super) relay_ref: Option<String>,
    pub(super) lifetime: Lifetime,
}

#[derive(Clone)]
pub(super) struct Snapshot {
    pub(super) epoch: u64,
    pub(super) generation: u64,
    pub(super) library: String,
}

impl Snapshot {
    pub(super) fn matches(&self, vault: Vault<'_>) -> bool {
        matches!(vault, Vault::Open{epoch,generation,library,..} if epoch == self.epoch && generation == self.generation && library == self.library)
    }
}

pub(super) struct Offers {
    pub(super) query: Query,
    pub(super) snapshot: Snapshot,
    pub(super) entries: HashMap<String, EntryId>,
    pub(super) confirm: Option<(EntryId, String)>,
}

pub(crate) struct UnlockLease {
    epoch: u64,
    lifetime: Lifetime,
    revoked: AtomicBool,
}

/// A single pending browser unlock per core. The connection owns the lease, so
/// disconnect and cancel free the slot without a separate notification.
#[derive(Default)]
pub(crate) struct UnlockSlot(Weak<UnlockLease>);

impl UnlockSlot {
    pub(crate) fn claim(&mut self, epoch: u64, lifetime: Lifetime) -> Option<Arc<UnlockLease>> {
        if let Some(active) = self.0.upgrade() {
            if active.epoch == epoch && active.lifetime.valid(lifetime.wall_start) {
                return None;
            }
            active.revoked.store(true, Ordering::Release);
        }
        let lease = Arc::new(UnlockLease {
            epoch,
            lifetime,
            revoked: AtomicBool::new(false),
        });
        self.0 = Arc::downgrade(&lease);
        Some(lease)
    }
}

impl UnlockLease {
    pub(crate) fn valid(&self, now: u64, epoch: u64) -> bool {
        self.epoch == epoch && self.lifetime.valid(now) && !self.revoked.load(Ordering::Acquire)
    }
}

impl Drop for UnlockSlot {
    fn drop(&mut self) {
        if let Some(active) = self.0.upgrade() {
            active.revoked.store(true, Ordering::Release);
        }
    }
}

pub(super) struct LockedQuery {
    pub(super) query: Query,
    pub(super) lease: Arc<UnlockLease>,
    pub(super) library: String,
    pub(super) activating: bool,
}

impl LockedQuery {
    pub(super) fn matches(&self, vault: Vault<'_>) -> bool {
        match vault {
            Vault::Locked { epoch, library } | Vault::Open { epoch, library, .. } => {
                !self.lease.revoked.load(Ordering::Acquire)
                    && self.lease.epoch == epoch
                    && self.library == library
            }
            Vault::Unavailable => false,
        }
    }
}

pub(super) struct Relay {
    pub(super) context: Context,
    pub(super) snapshot: Snapshot,
    pub(super) entry: EntryId,
    pub(super) token: String,
    pub(super) lifetime: Lifetime,
}

impl Relay {
    pub(super) fn started_at(&self) -> u64 {
        self.lifetime.monotonic_start
    }
}

pub(super) struct CopyReceipt {
    pub(super) operation: String,
    pub(super) request_id: String,
    pub(super) snapshot: Snapshot,
    pub(super) lifetime: Lifetime,
}
