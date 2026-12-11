use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

use super::lease::{LIFETIME_MS, Lifetime};

struct FakeClock(AtomicU64);

impl FakeClock {
    fn new(ms: u64) -> Self {
        Self(AtomicU64::new(ms))
    }

    fn advance(&self, delta_ms: u64) {
        self.0.fetch_add(delta_ms, Ordering::SeqCst);
    }
}

impl crate::Clock for FakeClock {
    fn wall_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }

    fn monotonic_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }
}

#[test]
fn release_keeps_the_original_request_deadline_and_rejects_clock_rollback() {
    let clock = Arc::new(FakeClock::new(1_000));
    let request = Lifetime::new(10_000, clock.clone());
    clock.advance(40_000);
    let release = request.for_release(50_000, u64::MAX);
    assert!(!release.valid(49_999));
    assert!(release.valid(69_999));
    assert!(!release.valid(70_000));
    clock.advance(19_999);
    assert!(release.valid(50_000));
    clock.advance(1);
    assert!(!release.valid(50_000));
}

#[test]
fn released_code_expires_at_the_period_boundary_on_either_clock() {
    let clock = Arc::new(FakeClock::new(5_000));
    let request = Lifetime::new(10_000, clock.clone());
    clock.advance(40_000);
    let release = request.for_release(50_000, 60_000);
    assert!(release.valid(59_999));
    assert!(!release.valid(60_000));
    clock.advance(9_999);
    assert!(release.valid(50_000));
    clock.advance(1);
    assert!(!release.valid(50_000));
}

#[test]
fn for_release_cannot_resurrect_an_expired_or_rolled_back_request() {
    let clock = Arc::new(FakeClock::new(1_000));
    let request = Lifetime::new(10_000, clock.clone());
    let rolled_back = request.for_release(9_999, u64::MAX);
    assert!(!rolled_back.valid(9_999));
    assert!(!rolled_back.valid(10_000));

    clock.advance(LIFETIME_MS);
    let expired = request.for_release(10_500, u64::MAX);
    assert!(!expired.valid(10_500));
}
