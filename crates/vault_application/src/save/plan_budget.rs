//! Returned plans retain quota independently of ticket/session/host lifetime.
use super::SavePlan;
use crate::{byte_budget::ByteBudget, storage::MAX_SNAPSHOT_BYTES};
use std::sync::{Arc, OnceLock};
pub(crate) const IMAGE_PLAN_BYTES: usize = 256 * 1024 * 1024;
pub(crate) const MAX_RESERVATION: usize = MAX_SNAPSHOT_BYTES + std::mem::size_of::<SavePlan>();
pub(crate) fn shared() -> Arc<ByteBudget> {
    static BUDGET: OnceLock<Arc<ByteBudget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(ByteBudget::new(IMAGE_PLAN_BYTES)))
        .clone()
}
