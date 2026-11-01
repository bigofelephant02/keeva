//! Owned app-private metadata directories. No public-directory grants, credentials
//! or business state copies. Core owns configuration and journal publication.
//! The source map releases its handles on clear; outstanding Core cleanup debts
//! may retain a journal FD until their exact retirement finishes.
#![cfg(all(unix, feature = "local-product"))]
use crate::{Status, guard};
use std::{
    collections::BTreeMap,
    fs::File,
    io,
    os::{
        fd::{AsFd, FromRawFd},
        unix::fs::MetadataExt,
    },
    sync::{
        Arc, Mutex, OnceLock, Weak,
        atomic::{AtomicBool, Ordering},
    },
};
use vault_application::{
    CoreHost,
    quick_unlock::{
        EnrollmentConfigurationOwner, EnrollmentConfigurationPublication,
        EnrollmentConfigurationRecord, EnrollmentConfigurationStore, EnrollmentJournal,
        EnrollmentJournalPublication, EnrollmentJournalRecord, EnrollmentSourceIdentity,
        QuickUnlockConfigurationPublication,
    },
};
use vault_domain::CoreError;
use vault_storage::{
    authorized::{NamespaceFence, NamespaceMutation},
    quick_unlock::{FileEnrollmentJournal, configuration::FileEnrollmentConfiguration},
};

const MAX_WORKSPACES: usize = 64;
type Identity = (u64, u64);
struct PrivateFence;
impl NamespaceFence for PrivateFence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        // Core's publication has already acquired the lifecycle/config fence.
        // Do not query Core or perform anything but the sealed namespace syscall.
        mutation.execute()
    }
}
struct OwnedJournal {
    directory: File,
}
impl EnrollmentJournal for OwnedJournal {
    fn persist(
        &self,
        row: EnrollmentJournalRecord,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        FileEnrollmentJournal::with_namespace(
            self.directory.as_fd(),
            &PrivateFence,
            &crate::enrollment_namespace::MacEnrollmentNamespace,
        )?
        .persist(row, publication)
    }
    fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
        FileEnrollmentJournal::with_namespace(
            self.directory.as_fd(),
            &PrivateFence,
            &crate::enrollment_namespace::MacEnrollmentNamespace,
        )?
        .load()
    }
}
struct OwnedConfiguration {
    directory: File,
}
impl EnrollmentConfigurationStore for OwnedConfiguration {
    fn with_exact_current(
        &self,
        expected: EnrollmentConfigurationRecord,
        publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<vault_application::SessionToken, CoreError> {
        FileEnrollmentConfiguration::with_namespace(
            self.directory.as_fd(),
            &PrivateFence,
            &crate::enrollment_namespace::MacEnrollmentNamespace,
        )?
        .with_exact_current(expected, publication)
    }

    fn persist(
        &self,
        expected: Option<EnrollmentConfigurationRecord>,
        next: EnrollmentConfigurationRecord,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        FileEnrollmentConfiguration::with_namespace(
            self.directory.as_fd(),
            &PrivateFence,
            &crate::enrollment_namespace::MacEnrollmentNamespace,
        )?
        .persist(expected, next, publication)
    }
    fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
        FileEnrollmentConfiguration::with_namespace(
            self.directory.as_fd(),
            &PrivateFence,
            &crate::enrollment_namespace::MacEnrollmentNamespace,
        )?
        .load()
    }
}
fn duplicate(raw: i32) -> Result<(File, Identity), CoreError> {
    if raw < 0 {
        return Err(CoreError::InvalidArgument);
    }
    // SAFETY: fcntl accepts any integer FD and reports EBADF for a closed one.
    // A successful F_DUPFD_CLOEXEC returns a new independently owned descriptor.
    let copied = unsafe { libc::fcntl(raw, libc::F_DUPFD_CLOEXEC, 0) };
    if copied < 0 {
        return Err(match io::Error::last_os_error().raw_os_error() {
            Some(libc::EBADF | libc::EINVAL) => CoreError::InvalidArgument,
            Some(libc::EMFILE | libc::ENFILE) => CoreError::ResourceLimit,
            _ => CoreError::Internal,
        });
    }
    // SAFETY: copied is a freshly duplicated descriptor, owned exactly here.
    let file = unsafe { File::from_raw_fd(copied) };
    let metadata = file.metadata().map_err(|_| CoreError::Internal)?;
    let identity = (metadata.dev(), metadata.ino());
    Ok((file, identity))
}
type Owners = BTreeMap<Identity, Weak<EnrollmentConfigurationOwner>>;
static OWNERS: OnceLock<Mutex<Owners>> = OnceLock::new();
fn owners() -> &'static Mutex<Owners> {
    OWNERS.get_or_init(Mutex::default)
}
fn configuration(
    directory: File,
    identity: Identity,
) -> Result<Arc<EnrollmentConfigurationOwner>, CoreError> {
    {
        let mut cache = owners().lock().map_err(|_| CoreError::Internal)?;
        cache.retain(|_, owner| owner.strong_count() != 0);
        if let Some(owner) = cache.get(&identity).and_then(Weak::upgrade) {
            return Ok(owner);
        }
        if cache.len() >= MAX_WORKSPACES {
            return Err(CoreError::ResourceLimit);
        }
    }
    // All directory scanning, verification and sync occur outside registry locks.
    let loaded = EnrollmentConfigurationOwner::load(Arc::new(OwnedConfiguration { directory }))?;
    let mut cache = owners().lock().map_err(|_| CoreError::Internal)?;
    cache.retain(|_, owner| owner.strong_count() != 0);
    if let Some(owner) = cache.get(&identity).and_then(Weak::upgrade) {
        return Ok(owner);
    }
    if cache.len() >= MAX_WORKSPACES {
        return Err(CoreError::ResourceLimit);
    }
    cache.insert(identity, Arc::downgrade(&loaded));
    Ok(loaded)
}
pub struct QuickSourceWorkspace {
    ready: AtomicBool,
    host: Arc<CoreHost>,
    stable: EnrollmentSourceIdentity,
    journal: Arc<OwnedJournal>,
    configuration: Arc<EnrollmentConfigurationOwner>,
    journal_identity: Identity,
    configuration_identity: Identity,
}
impl QuickSourceWorkspace {
    pub fn stable_identity(&self) -> EnrollmentSourceIdentity {
        self.stable
    }
    pub fn journal(&self) -> Arc<dyn EnrollmentJournal> {
        self.journal.clone()
    }
    pub fn configuration(&self) -> Arc<EnrollmentConfigurationOwner> {
        self.configuration.clone()
    }
}
type Workspaces = BTreeMap<(u64, u64), Arc<QuickSourceWorkspace>>;
static WORKSPACES: OnceLock<Mutex<Workspaces>> = OnceLock::new();
fn workspaces() -> &'static Mutex<Workspaces> {
    WORKSPACES.get_or_init(Mutex::default)
}
fn current(owner: u64, source: u64, host: &Arc<CoreHost>) -> bool {
    crate::hosts()
        .get(owner)
        .ok()
        .is_some_and(|active| Arc::ptr_eq(&active, host))
        && host
            .host_snapshot()
            .ok()
            .is_some_and(|snapshot| snapshot.sources.iter().any(|s| s.handle == source))
}
/// Returns only the private metadata workspace; callers still need Core's exact
/// enrollment/quick-auth gates and registration::operation for an OS capability.
pub fn get(owner: u64, source: u64) -> Result<Arc<QuickSourceWorkspace>, CoreError> {
    let workspace = workspaces()
        .lock()
        .map_err(|_| CoreError::Internal)?
        .get(&(owner, source))
        .cloned()
        .ok_or(CoreError::NotFound)?;
    if !workspace.ready.load(Ordering::SeqCst) || !current(owner, source, &workspace.host) {
        return Err(CoreError::StaleEpoch);
    }
    Ok(workspace)
}
pub(crate) fn clear(owner: Option<u64>, source: Option<u64>) {
    let removed = if let Ok(mut all) = workspaces().lock() {
        let keys: Vec<_> = all
            .keys()
            .filter(|(h, s)| owner.is_none_or(|v| v == *h) && source.is_none_or(|v| v == *s))
            .copied()
            .collect();
        keys.into_iter()
            .filter_map(|key| all.remove(&key))
            .collect::<Vec<_>>()
    } else {
        Vec::new()
    };
    drop(removed);
}
fn attach(
    owner: u64,
    source: u64,
    stable: EnrollmentSourceIdentity,
    journal_fd: i32,
    config_fd: i32,
) -> Result<(), CoreError> {
    let host = crate::hosts().get(owner)?;
    if !current(owner, source, &host) {
        return Err(CoreError::InvalidHandle);
    }
    let (journal_file, journal_identity) = duplicate(journal_fd)?;
    let (configuration_file, configuration_identity) = duplicate(config_fd)?;
    if journal_identity == configuration_identity {
        return Err(CoreError::InvalidArgument);
    }
    // Constructors validate private 0700/euid directories even on a cache hit.
    FileEnrollmentJournal::with_namespace(
        journal_file.as_fd(),
        &PrivateFence,
        &crate::enrollment_namespace::MacEnrollmentNamespace,
    )?;
    FileEnrollmentConfiguration::with_namespace(
        configuration_file.as_fd(),
        &PrivateFence,
        &crate::enrollment_namespace::MacEnrollmentNamespace,
    )?;
    let configuration = configuration(configuration_file, configuration_identity)?;
    let workspace = Arc::new(QuickSourceWorkspace {
        ready: AtomicBool::new(false),
        host: host.clone(),
        stable,
        journal: Arc::new(OwnedJournal {
            directory: journal_file,
        }),
        configuration,
        journal_identity,
        configuration_identity,
    });
    {
        let mut all = workspaces().lock().map_err(|_| CoreError::Internal)?;
        if let Some(existing) = all.get(&(owner, source)) {
            let same = existing.stable == stable
                && existing.journal_identity == journal_identity
                && existing.configuration_identity == configuration_identity
                && Arc::ptr_eq(&existing.host, &host);
            let ready = existing.ready.load(Ordering::SeqCst);
            drop(all);
            return if !same || !ready {
                Err(CoreError::Conflict)
            } else if current(owner, source, &host) {
                Ok(())
            } else {
                Err(CoreError::StaleEpoch)
            };
        }
        if all.len() >= MAX_WORKSPACES {
            return Err(CoreError::ResourceLimit);
        }
        // Reserve bounded map ownership before admitting Core's binding, so a
        // concurrent source cannot exhaust capacity after partial admission.
        all.insert((owner, source), workspace.clone());
    }
    let result =
        host.attach_enrollment_configuration(source, stable, workspace.configuration.clone());
    let valid = result.is_ok() && current(owner, source, &host);
    let mut all = workspaces().lock().map_err(|_| CoreError::Internal)?;
    if all
        .get(&(owner, source))
        .is_none_or(|entry| !Arc::ptr_eq(entry, &workspace))
    {
        return Err(CoreError::StaleEpoch);
    }
    if !valid {
        let removed = all.remove(&(owner, source));
        drop(all);
        drop(removed);
        return Err(result.err().unwrap_or(CoreError::StaleEpoch));
    }
    workspace.ready.store(true, Ordering::SeqCst);
    Ok(())
}

/// # Safety
/// stable points to 32 readable bytes for this synchronous call. FDs identify
/// distinct app-private owned directories and are borrowed only until return;
/// Rust duplicates them and never consumes the caller's descriptors.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_quick_source_attach(
    owner: u64,
    source: u64,
    stable: *const u8,
    journal_fd: i32,
    config_fd: i32,
) -> u32 {
    guard(|| {
        if stable.is_null() {
            return Err(Status::InvalidArgument);
        }
        let mut identity = [0; 32];
        // SAFETY: the caller provides exactly the documented readable span.
        identity.copy_from_slice(unsafe { std::slice::from_raw_parts(stable, 32) });
        let stable = EnrollmentSourceIdentity::new(identity).map_err(Status::from)?;
        attach(owner, source, stable, journal_fd, config_fd).map_err(Status::from)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::{fd::AsRawFd, unix::fs::PermissionsExt};
    struct Host {
        owner: u64,
        host: Arc<CoreHost>,
    }
    impl Host {
        fn new() -> Self {
            let owner = crate::hosts().create().unwrap();
            Self {
                owner,
                host: crate::hosts().get(owner).unwrap(),
            }
        }
        fn source(&self) -> u64 {
            self.host.source_create().unwrap()
        }
    }
    impl Drop for Host {
        fn drop(&mut self) {
            clear(Some(self.owner), None);
            if let Ok(host) = crate::hosts().remove(self.owner) {
                host.shutdown();
            }
        }
    }
    fn directory() -> (tempfile::TempDir, File) {
        let dir = tempfile::tempdir().unwrap();
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        let file = File::open(dir.path()).unwrap();
        (dir, file)
    }
    fn identity() -> EnrollmentSourceIdentity {
        let mut bytes = [1; 32];
        bytes[..8].copy_from_slice(&vault_application::allocate_handle().unwrap().to_le_bytes());
        EnrollmentSourceIdentity::new(bytes).unwrap()
    }
    #[test]
    fn owned_workspace_survives_caller_fd_close_and_source_clear_releases_map() {
        let host = Host::new();
        let source = host.source();
        let (_jdir, journal) = directory();
        let (_cdir, config) = directory();
        let stable = identity();
        assert_eq!(
            unsafe {
                kl_quick_source_attach(
                    host.owner,
                    source,
                    stable.bytes().as_ptr(),
                    journal.as_raw_fd(),
                    config.as_raw_fd(),
                )
            },
            0
        );
        let workspace = get(host.owner, source).unwrap();
        drop(journal);
        drop(config);
        assert!(workspace.journal().load().unwrap().is_empty());
        assert!(workspace.configuration().current(stable).unwrap().is_none());
        clear(Some(host.owner), Some(source));
        assert!(get(host.owner, source).is_err());
        // A retained Core debt may still finish metadata cleanup after the map
        // releases its ownership. This private FD is not a public file grant.
        assert!(workspace.journal().load().unwrap().is_empty());
    }
    #[test]
    fn identical_config_directory_reuses_one_owner_and_source_binding_is_immutable() {
        let first = Host::new();
        let second = Host::new();
        let a = first.source();
        let b = second.source();
        let (_ja, journal_a) = directory();
        let (_jb, journal_b) = directory();
        let (_cd, config) = directory();
        let stable = identity();
        attach(
            first.owner,
            a,
            stable,
            journal_a.as_raw_fd(),
            config.as_raw_fd(),
        )
        .unwrap();
        attach(
            second.owner,
            b,
            stable,
            journal_b.as_raw_fd(),
            config.as_raw_fd(),
        )
        .unwrap();
        let wa = get(first.owner, a).unwrap();
        let wb = get(second.owner, b).unwrap();
        assert!(Arc::ptr_eq(&wa.configuration(), &wb.configuration()));
        attach(
            first.owner,
            a,
            stable,
            journal_a.as_raw_fd(),
            config.as_raw_fd(),
        )
        .unwrap();
        assert!(
            attach(
                first.owner,
                a,
                identity(),
                journal_a.as_raw_fd(),
                config.as_raw_fd()
            )
            .is_err()
        );
        let (_other, other) = directory();
        assert!(
            attach(
                first.owner,
                a,
                stable,
                journal_a.as_raw_fd(),
                other.as_raw_fd()
            )
            .is_err()
        );
    }
    #[test]
    fn invalid_or_nonprivate_directories_never_admit_workspace() {
        let host = Host::new();
        let source = host.source();
        let (_jd, journal) = directory();
        let (cd, config) = directory();
        let stable = identity();
        assert!(attach(host.owner, source, stable, -1, config.as_raw_fd()).is_err());
        assert!(
            attach(
                host.owner,
                source,
                stable,
                journal.as_raw_fd(),
                journal.as_raw_fd()
            )
            .is_err()
        );
        std::fs::set_permissions(cd.path(), std::fs::Permissions::from_mode(0o755)).unwrap();
        assert!(
            attach(
                host.owner,
                source,
                stable,
                journal.as_raw_fd(),
                config.as_raw_fd()
            )
            .is_err()
        );
        assert!(get(host.owner, source).is_err());
        std::fs::set_permissions(cd.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        assert_eq!(
            unsafe {
                kl_quick_source_attach(
                    host.owner,
                    source,
                    std::ptr::null(),
                    journal.as_raw_fd(),
                    config.as_raw_fd(),
                )
            },
            Status::InvalidArgument as u32
        );
        assert_eq!(
            unsafe {
                kl_quick_source_attach(
                    host.owner,
                    source,
                    [0; 32].as_ptr(),
                    journal.as_raw_fd(),
                    config.as_raw_fd(),
                )
            },
            Status::InvalidArgument as u32
        );
        // A close-then-reuse integer would race other parallel FD tests.
        assert!(duplicate(i32::MAX).is_err());
    }
    #[test]
    fn source_and_host_revocation_reject_workspace_lookup() {
        let host = Host::new();
        let source = host.source();
        let (_jd, journal) = directory();
        let (_cd, config) = directory();
        attach(
            host.owner,
            source,
            identity(),
            journal.as_raw_fd(),
            config.as_raw_fd(),
        )
        .unwrap();
        host.host.source_revoke(source).unwrap();
        assert!(get(host.owner, source).is_err());
        assert!(
            attach(
                host.owner,
                source,
                identity(),
                journal.as_raw_fd(),
                config.as_raw_fd()
            )
            .is_err()
        );
    }
}
