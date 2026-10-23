//! Capacity-based owned byte reservations. Callers keep distinct pools and
//! must destroy charged buffers before returning their reservations.
use crate::storage::StorageError;
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
pub(crate) struct ByteBudget {
    used: AtomicUsize,
    limit: usize,
}
impl ByteBudget {
    pub(crate) fn new(limit: usize) -> Self {
        Self {
            used: AtomicUsize::new(0),
            limit,
        }
    }
    pub(crate) fn reserve(self: &Arc<Self>, bytes: usize) -> Result<ByteReservation, StorageError> {
        self.used
            .fetch_update(Ordering::AcqRel, Ordering::Acquire, |used| {
                used.checked_add(bytes).filter(|next| *next <= self.limit)
            })
            .map_err(|_| StorageError::ResourceLimit)?;
        Ok(ByteReservation {
            budget: self.clone(),
            bytes,
        })
    }
}
pub(crate) struct ByteReservation {
    budget: Arc<ByteBudget>,
    bytes: usize,
}
impl ByteReservation {
    pub(crate) fn covers(&self, budget: &Arc<ByteBudget>, bytes: usize) -> bool {
        Arc::ptr_eq(&self.budget, budget) && bytes <= self.bytes
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(crate) fn shrink_to(&mut self, actual: usize) -> Result<(), StorageError> {
        let freed = self
            .bytes
            .checked_sub(actual)
            .ok_or(StorageError::ResourceLimit)?;
        self.budget.used.fetch_sub(freed, Ordering::AcqRel);
        self.bytes = actual;
        Ok(())
    }
}
impl Drop for ByteReservation {
    fn drop(&mut self) {
        self.budget.used.fetch_sub(self.bytes, Ordering::AcqRel);
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn byte_reservations_check_overflow_and_return_capacity_on_actual_drop() {
        let budget = Arc::new(ByteBudget::new(10));
        let first = budget.reserve(6).unwrap();
        let second = budget.reserve(4).unwrap();
        assert_eq!(budget.reserve(1).err(), Some(StorageError::ResourceLimit));
        assert_eq!(
            budget.reserve(usize::MAX).err(),
            Some(StorageError::ResourceLimit)
        );
        drop(first);
        let mut reused = budget.reserve(6).unwrap();
        assert!(reused.covers(&budget, 6));
        assert!(!reused.covers(&budget, 7));
        assert!(!reused.covers(&Arc::new(ByteBudget::new(10)), 6));
        assert_eq!(reused.shrink_to(7), Err(StorageError::ResourceLimit));
        reused.shrink_to(2).unwrap();
        assert!(reused.covers(&budget, 2));
        assert!(!reused.covers(&budget, 3));
        assert!(budget.reserve(4).is_ok());
        drop(second);
        drop(reused);
        assert_eq!(budget.used.load(Ordering::Acquire), 0);
    }
}
