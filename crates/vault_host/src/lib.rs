//! Shared host registry, intended to become the single owner used by both the
//! Native C ABI and the FRB bridge. Not wired yet.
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
    pub fn create(&self) -> Result<u64, CoreError> {
        let mut hosts = self.hosts.lock().map_err(|_| CoreError::Internal)?;
        if hosts.len() >= 16 {
            return Err(CoreError::ResourceLimit);
        }
        let handle = allocate_handle()?;
        hosts.insert(handle, Arc::new(CoreHost::default()));
        Ok(handle)
    }

    pub fn first(&self) -> Result<Arc<CoreHost>, CoreError> {
        self.hosts
            .lock()
            .map_err(|_| CoreError::Internal)?
            .values()
            .next()
            .cloned()
            .ok_or(CoreError::InvalidHandle)
    }

    pub fn get(&self, handle: u64) -> Result<Arc<CoreHost>, CoreError> {
        self.hosts
            .lock()
            .map_err(|_| CoreError::Internal)?
            .get(&handle)
            .cloned()
            .ok_or(CoreError::InvalidHandle)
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
