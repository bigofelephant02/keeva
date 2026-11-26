//! Shared cached/pending source ciphertext pool. Not total process RSS.
pub(crate) use crate::byte_budget::{
    ByteBudget as CacheBudget, ByteReservation as CacheReservation,
};
use std::sync::{Arc, OnceLock};
const IMAGE_CACHE_BYTES: usize = 256 * 1024 * 1024;
pub(crate) fn shared_cache_budget() -> Arc<CacheBudget> {
    static BUDGET: OnceLock<Arc<CacheBudget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(CacheBudget::new(IMAGE_CACHE_BYTES)))
        .clone()
}
