//! Shared host registry used by both the Native C ABI and the FRB bridge.
use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
};
use vault_application::{CoreHost, allocate_handle};
use vault_domain::CoreError;

#[derive(Default)]
pub struct HostRegistry {
    hosts: Mutex<BTreeMap<u64, Arc<CoreHost>>>,
}

impl HostRegistry {
    pub fn handles(&self) -> Result<Vec<u64>, CoreError> {
        let hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        Ok(hosts.keys().copied().collect())
    }

    pub fn create(&self) -> Result<u64, CoreError> {
        let mut hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        if hosts.len() >= 16 {
            return Err(CoreError::ResourceLimit);
        }
        let handle = allocate_handle()?;
        hosts.insert(handle, Arc::new(CoreHost::default()));
        Ok(handle)
    }

    pub fn get(&self, handle: u64) -> Result<Arc<CoreHost>, CoreError> {
        self.hosts
            .lock()
            .map_err(|_| CoreError::Internal)?
            .get(&handle)
            .cloned()
            .ok_or(CoreError::InvalidHandle)
    }

    /// Serialize owner validation and handle registration against removal.
    /// The synchronous callback must not re-enter this registry.
    pub fn with_current<T>(
        &self,
        handle: u64,
        expected: &Arc<CoreHost>,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        if !hosts
            .get(&handle)
            .is_some_and(|host| Arc::ptr_eq(host, expected))
        {
            return Err(CoreError::InvalidHandle);
        }
        let result = action();
        drop(hosts);
        Ok(result)
    }

    /// Replace the exact old owner only after the candidate has a usable
    /// source. Failed adoption leaves the old owner registered and usable.
    pub fn adopt_source(
        &self,
        candidate: u64,
        source: u64,
        previous: Option<u64>,
    ) -> Result<(), CoreError> {
        let mut hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        let (new_host, old_host) = Self::source_adoption_hosts(&hosts, candidate, previous)?;
        new_host.adopt_prepared_source(source, old_host)?;
        if let Some(id) = previous {
            hosts.remove(&id);
        }
        Ok(())
    }

    pub fn check_source_adoption(
        &self,
        candidate: u64,
        source: u64,
        previous: Option<u64>,
    ) -> Result<(), CoreError> {
        let hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        let (new_host, old_host) = Self::source_adoption_hosts(&hosts, candidate, previous)?;
        new_host.check_source_adoption(source, old_host)
    }

    fn source_adoption_hosts(
        hosts: &BTreeMap<u64, Arc<CoreHost>>,
        candidate: u64,
        previous: Option<u64>,
    ) -> Result<(&CoreHost, Option<&CoreHost>), CoreError> {
        if previous == Some(candidate) {
            return Err(CoreError::InvalidArgument);
        }
        let new_host = hosts.get(&candidate).ok_or(CoreError::InvalidHandle)?;
        let old_host = previous
            .map(|id| hosts.get(&id).ok_or(CoreError::InvalidHandle))
            .transpose()?;
        Ok((new_host, old_host.map(Arc::as_ref)))
    }

    pub fn remove(&self, handle: u64) -> Result<Arc<CoreHost>, CoreError> {
        self.hosts
            .lock()
            .map_err(|_| CoreError::Internal)?
            .remove(&handle)
            .ok_or(CoreError::InvalidHandle)
    }

    pub fn drain(&self) -> Vec<Arc<CoreHost>> {
        let mut hosts = self.hosts.lock().unwrap_or_else(|error| error.into_inner());
        std::mem::take(&mut *hosts).into_values().collect()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn len(&self) -> usize {
        self.hosts
            .lock()
            .map(|hosts| hosts.len())
            .unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adoption_requires_a_complete_candidate_and_retires_the_old_host_once() {
        let registry = HostRegistry::default();
        let old = registry.create().unwrap();
        let old_host = registry.get(old).unwrap();
        let new = registry.create().unwrap();
        let new_host = registry.get(new).unwrap();
        let source = new_host.source_create().unwrap();
        assert_eq!(
            registry.check_source_adoption(new, source, Some(old)),
            Err(CoreError::Conflict)
        );
        assert_eq!(
            registry.adopt_source(new, source, Some(old)),
            Err(CoreError::Conflict)
        );
        assert!(registry.get(old).is_ok());
        let read = new_host.source_read_begin(source).unwrap();
        new_host.source_read_publish(read, b"synthetic").unwrap();
        registry
            .check_source_adoption(new, source, Some(old))
            .unwrap();
        assert!(registry.get(old).is_ok());
        registry.adopt_source(new, source, Some(old)).unwrap();
        assert!(registry.get(old).is_err());
        assert!(matches!(
            old_host.source_create(),
            Err(CoreError::InvalidHandle)
        ));
        assert!(new_host.source_read_begin(source).is_ok());
        assert_eq!(
            registry.adopt_source(new, source, None),
            Err(CoreError::Conflict)
        );
    }

    #[test]
    fn owner_registration_is_serialized_with_removal() {
        use std::{
            sync::{Barrier, mpsc},
            thread,
            time::Duration,
        };
        let registry = Arc::new(HostRegistry::default());
        let owner = registry.create().unwrap();
        let host = registry.get(owner).unwrap();
        let entered = Arc::new(Barrier::new(2));
        let release = Arc::new(Barrier::new(2));
        let registering = {
            let registry = registry.clone();
            let entered = entered.clone();
            let release = release.clone();
            thread::spawn(move || {
                registry
                    .with_current(owner, &host, || {
                        entered.wait();
                        release.wait();
                        17
                    })
                    .unwrap()
            })
        };
        entered.wait();
        let (started_tx, started_rx) = mpsc::channel();
        let (done_tx, done_rx) = mpsc::channel();
        let removing = {
            let registry = registry.clone();
            thread::spawn(move || {
                started_tx.send(()).unwrap();
                registry.remove(owner).unwrap();
                done_tx.send(()).unwrap();
            })
        };
        started_rx.recv().unwrap();
        assert!(done_rx.recv_timeout(Duration::from_millis(100)).is_err());
        release.wait();
        assert_eq!(registering.join().unwrap(), 17);
        done_rx.recv_timeout(Duration::from_secs(2)).unwrap();
        removing.join().unwrap();
        assert!(registry.get(owner).is_err());
    }

    #[test]
    fn registration_rejects_wrong_identity_and_removed_owner() {
        let registry = HostRegistry::default();
        let first = registry.create().unwrap();
        let second = registry.create().unwrap();
        let host = registry.get(first).unwrap();
        let other = registry.get(second).unwrap();
        assert!(matches!(
            registry.with_current(first, &other, || panic!("wrong owner registered")),
            Err(CoreError::InvalidHandle)
        ));
        registry.remove(first).unwrap();
        assert!(matches!(
            registry.with_current(first, &host, || panic!("removed owner registered")),
            Err(CoreError::InvalidHandle)
        ));
        registry.remove(second).unwrap();
    }

    #[test]
    fn registry_owns_handles_and_drains_on_shutdown() {
        let registry = HostRegistry::default();
        let handle = registry.create().unwrap();
        assert_eq!(registry.len(), 1);
        assert!(registry.get(handle).is_ok());
        assert!(registry.remove(handle).is_ok());
        assert!(registry.get(handle).is_err());
        let _ = registry.create().unwrap();
        assert_eq!(registry.drain().len(), 1);
        assert_eq!(registry.len(), 0);
    }
}
