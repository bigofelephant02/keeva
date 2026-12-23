//! Single-thread deadline scheduler replacing Dart `EffectHost._wake`.
//! Tracks the earliest requested deadline across all `WakeAt` emitters.

use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub(crate) fn now_wall_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or(Duration::ZERO)
        .as_millis() as u64
}

struct WakeState {
    deadline_ms: Option<u64>,
    wake_now: bool,
    stopped: bool,
}

pub(crate) struct WakeScheduler {
    shared: Arc<(Mutex<WakeState>, Condvar)>,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl WakeScheduler {
    pub(crate) fn new<F>(on_wake: F) -> Self
    where
        F: Fn(u64) + Send + Sync + 'static,
    {
        let shared = Arc::new((
            Mutex::new(WakeState {
                deadline_ms: None,
                wake_now: false,
                stopped: false,
            }),
            Condvar::new(),
        ));
        let worker_shared = Arc::clone(&shared);
        let handle = thread::Builder::new()
            .name("keeva-wake".to_owned())
            .spawn(move || {
                let (lock, cv) = &*worker_shared;
                loop {
                    let fire_now = {
                        let mut state = lock.lock().unwrap_or_else(|e| e.into_inner());
                        loop {
                            if state.stopped {
                                return;
                            }
                            if state.wake_now {
                                state.wake_now = false;
                                break true;
                            }
                            match state.deadline_ms {
                                None => {
                                    state = cv.wait(state).unwrap_or_else(|e| e.into_inner());
                                }
                                Some(deadline) => {
                                    let now = now_wall_ms();
                                    if now >= deadline {
                                        state.deadline_ms = None;
                                        break true;
                                    }
                                    let wait_dur = Duration::from_millis(deadline - now);
                                    let (next, _) = cv
                                        .wait_timeout(state, wait_dur)
                                        .unwrap_or_else(|e| e.into_inner());
                                    state = next;
                                }
                            }
                        }
                    };
                    if fire_now {
                        on_wake(now_wall_ms());
                    }
                }
            })
            .expect("spawn keeva-wake thread");
        Self {
            shared,
            thread: Mutex::new(Some(handle)),
        }
    }

    pub(crate) fn schedule(&self, at_ms: u64) {
        let (lock, cv) = &*self.shared;
        let mut state = lock.lock().unwrap_or_else(|e| e.into_inner());
        if state.stopped {
            return;
        }
        state.deadline_ms = Some(state.deadline_ms.map_or(at_ms, |prev| prev.min(at_ms)));
        cv.notify_one();
    }

    pub(crate) fn wake_now(&self) {
        let (lock, cv) = &*self.shared;
        let mut state = lock.lock().unwrap_or_else(|e| e.into_inner());
        if state.stopped {
            return;
        }
        state.wake_now = true;
        cv.notify_one();
    }

    pub(crate) fn shutdown(&self) {
        let (lock, cv) = &*self.shared;
        {
            let mut state = lock.lock().unwrap_or_else(|e| e.into_inner());
            state.stopped = true;
            state.deadline_ms = None;
            cv.notify_all();
        }
        if let Some(handle) = self.thread.lock().unwrap_or_else(|e| e.into_inner()).take() {
            let _ = handle.join();
        }
    }
}

impl Drop for WakeScheduler {
    fn drop(&mut self) {
        self.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn wake_scheduler_keeps_earliest_deadline_and_supports_wake_now() {
        let count = Arc::new(AtomicUsize::new(0));
        let count_c = Arc::clone(&count);
        let scheduler = WakeScheduler::new(move |_| {
            count_c.fetch_add(1, Ordering::SeqCst);
        });
        let now = now_wall_ms();
        scheduler.schedule(now + 10_000);
        scheduler.schedule(now + 40);
        scheduler.schedule(now + 5_000);
        thread::sleep(Duration::from_millis(120));
        assert!(count.load(Ordering::SeqCst) >= 1);

        let before = count.load(Ordering::SeqCst);
        scheduler.wake_now();
        thread::sleep(Duration::from_millis(60));
        assert!(count.load(Ordering::SeqCst) > before);
        scheduler.shutdown();
    }
}
