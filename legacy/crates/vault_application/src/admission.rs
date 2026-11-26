//! Actual unlock work admission, independent of codec and lifecycle invalidation.
use crate::{CoreError, CoreHost};
use std::sync::{
    Arc, OnceLock,
    atomic::{AtomicUsize, Ordering},
};
pub(crate) const MAX_UNLOCKS_IN_FLIGHT: usize = 4;

// Shared by all default hosts in this Application library image. This bounds
// actual workers, not KDF execution duration or resident model bytes.
const MAX_IMAGE_UNLOCKS: usize = 16;
pub(crate) struct UnlockBudget {
    active: AtomicUsize,
    limit: usize,
}
impl UnlockBudget {
    fn new(limit: usize) -> Self {
        Self {
            active: AtomicUsize::new(0),
            limit,
        }
    }
    fn acquire(&self) -> Result<ImagePermit<'_>, CoreError> {
        self.active
            .fetch_update(Ordering::AcqRel, Ordering::Acquire, |active| {
                (active < self.limit).then(|| active + 1)
            })
            .map_err(|_| CoreError::ResourceLimit)?;
        Ok(ImagePermit(self))
    }
}
pub(crate) fn shared_unlock_budget() -> Arc<UnlockBudget> {
    static BUDGET: OnceLock<Arc<UnlockBudget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(UnlockBudget::new(MAX_IMAGE_UNLOCKS)))
        .clone()
}
struct ImagePermit<'a>(&'a UnlockBudget);
impl Drop for ImagePermit<'_> {
    fn drop(&mut self) {
        self.0.active.fetch_sub(1, Ordering::AcqRel);
    }
}

pub(crate) struct UnlockPermit<'a> {
    host: &'a CoreHost,
    _image: ImagePermit<'a>,
    pub generation: u64,
}
impl Drop for UnlockPermit<'_> {
    fn drop(&mut self) {
        // lock_all/shutdown revoke publication, but do not stop the worker.
        // Recover the mutex even after a contained codec unwind so the slot
        // remains owned until the actual synchronous work has left its stack.
        let mut state = self
            .host
            .state
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        state.unlocks_in_flight -= 1;
    }
}
impl CoreHost {
    pub(crate) fn begin_unlock(&self) -> Result<UnlockPermit<'_>, CoreError> {
        let mut state = self.state()?;
        if state.unlocks_in_flight >= MAX_UNLOCKS_IN_FLIGHT
            || state.sessions.len() + state.unlocks_in_flight >= 64
        {
            return Err(CoreError::ResourceLimit);
        }
        let image = self.unlock_budget.acquire()?;
        state.unlocks_in_flight += 1;
        Ok(UnlockPermit {
            host: self,
            _image: image,
            generation: state.generation,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{UnlockCredentials, VaultCodec, VaultDocument};
    use std::sync::{Arc, Barrier, mpsc};
    use std::time::Duration;
    use vault_domain::EntrySummary;
    struct Document;
    impl VaultDocument for Document {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
    }
    struct Paused {
        entered: mpsc::Sender<()>,
        resume: Arc<Barrier>,
    }
    impl VaultCodec for Paused {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.entered.send(()).unwrap();
            self.resume.wait();
            Ok(Box::new(Document))
        }
    }
    struct Immediate;
    impl VaultCodec for Immediate {
        fn unlock(&self, _: &[u8], password: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            if password.is_empty() {
                Err(CoreError::AuthenticationFailed)
            } else {
                Ok(Box::new(Document))
            }
        }
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic"),
            keyfile: None,
        }
    }
    #[test]
    fn direct_and_source_unlocks_share_slots_until_revoked_work_returns() {
        for shutdown in [false, true] {
            let host = Arc::new(CoreHost::default());
            let source = host.source_create().unwrap();
            let ticket = host.source_read_begin(source).unwrap();
            host.source_read_publish(ticket, b"synthetic").unwrap();
            let (sender, receiver) = mpsc::channel();
            let resume = Arc::new(Barrier::new(MAX_UNLOCKS_IN_FLIGHT + 1));
            let mut workers = vec![];
            for index in 0..MAX_UNLOCKS_IN_FLIGHT {
                let host = host.clone();
                let codec = Paused {
                    entered: sender.clone(),
                    resume: resume.clone(),
                };
                workers.push(std::thread::spawn(move || {
                    if index % 2 == 0 {
                        host.unlock(&codec, b"synthetic", "synthetic")
                    } else {
                        host.unlock_source(&codec, source, credentials())
                    }
                }));
            }
            for _ in 0..MAX_UNLOCKS_IN_FLIGHT {
                receiver.recv_timeout(Duration::from_secs(2)).unwrap();
            }
            let fifth = host.unlock(&Immediate, b"synthetic", "synthetic").err();
            let fifth_source = host.unlock_source(&Immediate, source, credentials()).err();
            if shutdown {
                host.shutdown();
            } else {
                host.lock_all().unwrap();
            }
            let after_revoke = host.unlock(&Immediate, b"synthetic", "synthetic").err();
            // Release before assertions so a regression cannot leave paused workers.
            resume.wait();
            for worker in workers {
                assert_eq!(
                    worker.join().unwrap().err(),
                    Some(if shutdown {
                        CoreError::InvalidHandle
                    } else {
                        CoreError::StaleEpoch
                    })
                );
            }
            assert_eq!(fifth, Some(CoreError::ResourceLimit));
            assert_eq!(fifth_source, Some(CoreError::ResourceLimit));
            assert_eq!(
                after_revoke,
                Some(if shutdown {
                    CoreError::InvalidHandle
                } else {
                    CoreError::ResourceLimit
                })
            );
            assert_eq!(host.state.lock().unwrap().unlocks_in_flight, 0);
            if !shutdown {
                assert!(host.unlock(&Immediate, b"synthetic", "synthetic").is_ok());
            }
        }
    }
    #[test]
    fn failed_reads_credentials_and_full_sessions_release_or_refuse_before_codec() {
        let host = CoreHost::default();
        for _ in 0..8 {
            assert_eq!(
                host.unlock(&Immediate, b"synthetic", "").err(),
                Some(CoreError::AuthenticationFailed)
            );
            assert_eq!(
                host.unlock_source(&Immediate, 0, credentials()).err(),
                Some(CoreError::InvalidHandle)
            );
        }
        assert_eq!(host.state.lock().unwrap().unlocks_in_flight, 0);
        for _ in 0..64 {
            host.unlock(&Immediate, b"synthetic", "synthetic").unwrap();
        }
        // Empty password would fail authentication if the codec were called.
        assert_eq!(
            host.unlock(&Immediate, b"synthetic", "").err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(host.state.lock().unwrap().unlocks_in_flight, 0);
    }
    #[test]
    fn separate_hosts_share_real_work_budget_even_after_one_is_shutdown() {
        let budget = Arc::new(UnlockBudget::new(4));
        let make_host = || {
            Arc::new(CoreHost {
                state: Default::default(),
                unlock_budget: budget.clone(),
                ..CoreHost::default()
            })
        };
        let hosts = [make_host(), make_host()];
        let sources: Vec<_> = hosts
            .iter()
            .map(|host| {
                let source = host.source_create().unwrap();
                let ticket = host.source_read_begin(source).unwrap();
                host.source_read_publish(ticket, b"synthetic").unwrap();
                source
            })
            .collect();
        let (sender, receiver) = mpsc::channel();
        let resume = Arc::new(Barrier::new(5));
        let mut workers = vec![];
        for index in 0..4 {
            let host = hosts[index % 2].clone();
            let source = sources[index % 2];
            let codec = Paused {
                entered: sender.clone(),
                resume: resume.clone(),
            };
            workers.push(std::thread::spawn(move || {
                if index < 2 {
                    host.unlock(&codec, b"synthetic", "synthetic")
                } else {
                    host.unlock_source(&codec, source, credentials())
                }
            }));
        }
        for _ in 0..4 {
            receiver.recv_timeout(Duration::from_secs(2)).unwrap();
        }
        let refused = hosts[1].unlock(&Immediate, b"synthetic", "synthetic").err();
        hosts[0].shutdown();
        let still_refused = hosts[1]
            .unlock_source(&Immediate, sources[1], credentials())
            .err();
        resume.wait();
        for (index, worker) in workers.into_iter().enumerate() {
            if index % 2 == 0 {
                assert_eq!(worker.join().unwrap().err(), Some(CoreError::InvalidHandle));
            } else {
                assert!(worker.join().unwrap().is_ok());
            }
        }
        assert_eq!(refused, Some(CoreError::ResourceLimit));
        assert_eq!(still_refused, Some(CoreError::ResourceLimit));
        assert_eq!(budget.active.load(Ordering::Acquire), 0);
        // Errors also return image-wide capacity, without touching another host.
        assert_eq!(
            hosts[1].unlock(&Immediate, b"synthetic", "").err(),
            Some(CoreError::AuthenticationFailed)
        );
        assert!(
            hosts[1]
                .unlock_source(&Immediate, sources[1], credentials())
                .is_ok()
        );
        assert_eq!(budget.active.load(Ordering::Acquire), 0);
        // Production construction always shares one image-wide pool.
        let defaults = [CoreHost::default(), CoreHost::default()];
        assert!(Arc::ptr_eq(
            &defaults[0].unlock_budget,
            &defaults[1].unlock_budget
        ));
    }
}
