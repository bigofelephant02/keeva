//! Persistent, cross-platform recent-vault metadata. Host references stay opaque.
use crate::api::{BridgeMetadataScope, BridgeReadError as Error, BridgeRecentVault as Entry};
use std::{
    collections::{BTreeMap, HashSet},
    fs::{File, OpenOptions},
    future::Future,
    io::{ErrorKind, Read, Write},
    path::{Path, PathBuf},
    sync::Mutex,
};
use vault_application::{CoreHost, SessionToken};

const LIMIT: usize = 20;
const MAX_BYTES: u64 = 4 * 1024 * 1024;
const INDEX: &str = "recent-vaults-v1.json";

type ActiveRemembers = BTreeMap<PathBuf, BTreeMap<u64, HashSet<String>>>;
static ACTIVE_REMEMBERS: Mutex<ActiveRemembers> = Mutex::new(BTreeMap::new());

/// Keep removal history only as long as a platform reference is outstanding.
pub(crate) struct RememberIntent {
    directory: PathBuf,
    id: u64,
}
impl RememberIntent {
    pub(crate) fn begin(directory: &Path) -> Result<Self, Error> {
        let id = vault_application::allocate_handle()?;
        let mut active = ACTIVE_REMEMBERS.lock().map_err(|_| Error::Internal)?;
        active.entry(directory.to_owned()).or_default().insert(id, HashSet::new());
        Ok(Self { directory: directory.to_owned(), id })
    }

    fn check(&self, reference: &str) -> Result<(), Error> {
        let active = ACTIVE_REMEMBERS.lock().map_err(|_| Error::Internal)?;
        let removed = active.get(&self.directory).and_then(|intents| intents.get(&self.id))
            .ok_or(Error::StaleEpoch)?;
        if removed.iter().any(|old| same_reference(old, reference)) {
            return Err(Error::StaleEpoch);
        }
        Ok(())
    }
}

impl Drop for RememberIntent {
    fn drop(&mut self) {
        if let Ok(mut active) = ACTIVE_REMEMBERS.lock() {
            if let Some(intents) = active.get_mut(&self.directory) {
                intents.remove(&self.id);
                if intents.is_empty() {
                    active.remove(&self.directory);
                }
            }
        }
    }
}

fn same_reference(left: &str, right: &str) -> bool {
    if left == right {
        return true;
    }
    #[cfg(windows)]
    return crate::document_entry::same_recent_file_reference(left, right);
    #[cfg(not(windows))]
    false
}

#[derive(Clone)]
struct TitleBinding {
    source: u64,
    directory: PathBuf,
    reference: String,
}

static TITLE_BINDINGS: Mutex<BTreeMap<u64, TitleBinding>> = Mutex::new(BTreeMap::new());

/// Bind the file reference returned for an adopted source. Subsequent unlocks
/// and saves resolve the title target from the Rust session, never from a row.
pub(crate) fn bind_title_source(host: u64, source: u64, directory: &Path, reference: &str) -> Result<(), Error> {
    if !valid_reference(reference) { return Err(Error::InvalidArgument); }
    let mut bindings = TITLE_BINDINGS.lock().map_err(|_| Error::Internal)?;
    let state = crate::hosts().get(host)?.host_snapshot()?;
    if !state.sources.iter().any(|entry| entry.handle == source && entry.has_snapshot) {
        return Err(Error::StaleEpoch);
    }
    if let Some(previous) = bindings.get(&host) {
        if previous.source != source || previous.reference != reference || previous.directory.as_path() != directory {
            return Err(Error::Conflict);
        }
        return Ok(());
    }
    bindings.insert(host, TitleBinding { source, directory: directory.to_owned(), reference: reference.to_owned() });
    Ok(())
}

pub(crate) fn forget_title_source(host: u64) {
    TITLE_BINDINGS.lock().unwrap_or_else(|error| error.into_inner()).remove(&host);
}

pub(crate) fn refresh_bound_title(host: u64, token: SessionToken) -> Result<(), Error> {
    let binding = TITLE_BINDINGS.lock().map_err(|_| Error::Internal)?.get(&host).cloned();
    let Some(binding) = binding else { return Ok(()); };
    let owner = crate::hosts().get(host)?;
    let state = owner.host_snapshot()?;
    if !state.sessions.iter().any(|entry| entry.handle == token.handle && entry.epoch == token.epoch
        && entry.unlocked && entry.source == Some(binding.source)) {
        return Err(Error::StaleEpoch);
    }
    name_from_session(&binding.directory, &binding.reference, BridgeMetadataScope {
        host, session: token.handle, epoch: token.epoch,
    })
}

pub(crate) fn private_options() -> OpenOptions {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
        options.custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    options
}

pub(crate) fn require_private_file(file: &File) -> Result<(), Error> {
    let metadata = file.metadata().map_err(|_| Error::Internal)?;
    if !metadata.is_file() {
        return Err(Error::InvalidDatabase);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(Error::InvalidDatabase);
        }
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if metadata.uid() != unsafe { libc::geteuid() }
            || metadata.nlink() != 1
            || metadata.mode() & 0o7777 != 0o600
        {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(())
}

pub(crate) fn lock(directory: &Path, lock_name: &str) -> Result<File, Error> {
    let file = open_lock(directory, lock_name)?;
    file.lock().map_err(|_| Error::Internal)?;
    Ok(file)
}

fn open_lock(directory: &Path, lock_name: &str) -> Result<File, Error> {
    if !directory.is_absolute() {
        return Err(Error::InvalidArgument);
    }
    let metadata = directory
        .symlink_metadata()
        .map_err(|_| Error::InvalidArgument)?;
    if !metadata.is_dir() {
        return Err(Error::InvalidArgument);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(Error::InvalidArgument);
        }
    }
    let file = private_options()
        .write(true)
        .create(true)
        .truncate(false)
        .open(directory.join(lock_name))
        .map_err(|_| Error::Internal)?;
    require_private_file(&file)?;
    Ok(file)
}

pub(crate) fn reference_id(reference: &str) -> String {
    use sha2::{Digest, Sha256};
    use std::fmt::Write;

    let mut id = String::with_capacity(64);
    for byte in Sha256::digest(reference.as_bytes()) {
        write!(&mut id, "{byte:02x}").expect("writing to a String cannot fail");
    }
    id
}

/// Serialize operations on the same OS reference across threads and processes.
/// A reference whose effect is in flight must not block another reference.
fn lock_grant(directory: &Path, reference: &str) -> Result<File, Error> {
    let file = open_lock(directory, &format!("recent-grant-{}.lock", reference_id(reference)))?;
    file.try_lock().map_err(|_| Error::StorageUnavailable)?;
    Ok(file)
}

/// Decode only the formats actually written by the retired clients. The host
/// describes each surviving reference using its own filesystem or SAF provider.
pub(crate) fn legacy_references(format: crate::api::BridgeLegacyReferenceFormat, payload: &str) -> Result<Vec<String>, Error> {
    use crate::api::BridgeLegacyReferenceFormat::{ContentUris, LocalPaths};
    use serde_json::Value;
    if payload.len() > MAX_BYTES as usize { return Err(Error::ResourceLimit); }
    let value = serde_json::from_str(payload).map_err(|_| Error::InvalidDatabase)?;
    match (format, value) {
        (LocalPaths, Value::String(path)) if !path.is_empty() => Ok(vec![path]),
        (LocalPaths, Value::Array(values)) => Ok(values.into_iter().filter_map(|v| match v {
            Value::String(path) if !path.is_empty() => Some(path),
            _ => None,
        }).collect()),
        (ContentUris, value) => {
            let records = match value {
                Value::Array(records) if records.len() <= 10 => records,
                Value::Object(_) => vec![value],
                _ => return Err(Error::InvalidDatabase),
            };
            records.into_iter().map(|record| record.get("uri").and_then(Value::as_str)
                .filter(|uri| valid_reference(uri)).map(str::to_owned).ok_or(Error::InvalidDatabase)).collect()
        }
        _ => Err(Error::InvalidDatabase),
    }
}

fn valid_reference(reference: &str) -> bool {
    !reference.is_empty() && reference.len() <= 16 * 1024 && !reference.contains('\0')
}

fn valid(entry: &Entry) -> bool {
    let valid_text =
        |value: &str, max: usize| !value.is_empty() && value.len() <= max && !value.contains('\0');
    valid_reference(&entry.reference)
        && valid_text(&entry.filename, 1024)
        && entry
            .directory
            .as_ref()
            .is_none_or(|value| valid_text(value, 16 * 1024))
        && entry
            .title
            .as_ref()
            .is_none_or(|value| valid_text(value, 4096))
        && entry
            .format
            .as_deref()
            .is_none_or(|value| matches!(value, "4.0" | "4.1"))
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
struct Index {
    entries: Vec<Entry>,
    retired: Vec<String>,
}

#[derive(serde::Deserialize)]
#[serde(untagged)]
enum StoredIndex {
    Current(Index),
    Legacy(Vec<Entry>),
}

fn load(directory: &Path) -> Result<Option<Index>, Error> {
    let file = match private_options().open(directory.join(INDEX)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err(Error::Internal),
    };
    require_private_file(&file)?;
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(Error::ResourceLimit);
    }
    let index = match serde_json::from_slice(&bytes).map_err(|_| Error::InvalidDatabase)? {
        StoredIndex::Current(index) => index,
        StoredIndex::Legacy(entries) => Index {
            entries,
            retired: Vec::new(),
        },
    };
    let mut seen = HashSet::new();
    if index.entries.len() > LIMIT
        || index
            .entries
            .iter()
            .any(|entry| !valid(entry) || !seen.insert(entry.reference.as_str()))
        || index
            .retired
            .iter()
            .any(|reference| !valid_reference(reference) || !seen.insert(reference.as_str()))
    {
        return Err(Error::InvalidDatabase);
    }
    Ok(Some(index))
}

fn persist(directory: &Path, index: &Index) -> Result<(), Error> {
    persist_guarded(directory, index, None)
}

fn persist_guarded(
    directory: &Path,
    index: &Index,
    session: Option<(&CoreHost, SessionToken, u64)>,
) -> Result<(), Error> {
    let bytes = serde_json::to_vec(index).map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(Error::ResourceLimit);
    }
    let mut staged = tempfile::NamedTempFile::new_in(directory).map_err(|_| Error::Internal)?;
    staged.write_all(&bytes).map_err(|_| Error::Internal)?;
    staged.as_file().sync_all().map_err(|_| Error::Internal)?;
    let publish = || staged.persist(directory.join(INDEX)).map(|_| ()).map_err(|_| Error::Internal);
    if let Some((host, token, revision)) = session {
        host.publish_session_metadata(token, Some(revision), publish)?;
    } else {
        publish()?;
    }
    #[cfg(unix)]
    File::open(directory)
        .and_then(|file| file.sync_all())
        .map_err(|_| Error::Internal)?;
    Ok(())
}

pub(crate) fn read(
    directory: &Path,
    legacy: Option<Vec<Entry>>,
) -> Result<Option<Vec<Entry>>, Error> {
    let _lock = lock(directory, "recent-vaults.lock")?;
    if let Some(index) = load(directory)? {
        return Ok(Some(index.entries));
    }
    let Some(mut legacy) = legacy else {
        return Ok(None);
    };
    let mut seen = HashSet::new();
    legacy.retain(|entry| valid(entry) && seen.insert(entry.reference.clone()));
    legacy.truncate(LIMIT);
    let index = Index {
        entries: legacy,
        retired: Vec::new(),
    };
    persist(directory, &index)?;
    Ok(Some(index.entries))
}

pub(crate) async fn read_with_legacy<R: Future<Output = Option<Vec<Entry>>>>(
    directory: &Path,
    legacy: impl FnOnce() -> R,
) -> Result<Option<Vec<Entry>>, Error> {
    if let Some(entries) = read(directory, None)? {
        return Ok(Some(entries));
    }
    let observed = crate::app_preferences::wait_for_observation(legacy())
        .await
        .flatten();
    // Recheck even without a legacy reply: another command may have already
    // committed the current index while the observation was pending.
    read(directory, observed)
}

#[cfg(test)]
pub(crate) fn remember(directory: &Path, entry: Entry) -> Result<Option<String>, Error> {
    remember_with_cleanup(directory, entry, false)
}

fn remember_with_cleanup(
    directory: &Path,
    entry: Entry,
    releases_grants: bool,
) -> Result<Option<String>, Error> {
    commit_remember(directory, entry, releases_grants, None)
}

fn commit_remember(
    directory: &Path,
    mut entry: Entry,
    releases_grants: bool,
    intent: Option<&RememberIntent>,
) -> Result<Option<String>, Error> {
    if !valid(&entry) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, "recent-vaults.lock")?;
    if let Some(intent) = intent {
        intent.check(&entry.reference)?;
    }
    let mut index = load(directory)?.unwrap_or_default();
    index.entries.retain(|old| {
        let same = same_reference(&old.reference, &entry.reference);
        if same && entry.title.is_none() {
            entry.title = old.title.clone();
        }
        !same
    });
    index
        .retired
        .retain(|reference| reference != &entry.reference);
    index.entries.insert(0, entry);
    let retired = (index.entries.len() > LIMIT).then(|| index.entries.pop().unwrap().reference);
    if let Some(reference) = retired.as_ref().filter(|_| releases_grants) {
        index.retired.push(reference.clone());
    }
    persist(directory, &index)?;
    Ok(retired)
}

pub(crate) fn remove(
    directory: &Path,
    reference: &str,
    releases_grants: bool,
) -> Result<(), Error> {
    let _grant = releases_grants.then(|| lock_grant(directory, reference)).transpose()?;
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut index = load(directory)?.unwrap_or_default();
    let mut active = ACTIVE_REMEMBERS.lock().map_err(|_| Error::Internal)?;
    if let Some(position) = index
        .entries
        .iter()
        .position(|entry| entry.reference == reference)
    {
        let removed = index.entries.remove(position);
        if releases_grants {
            index.retired.push(removed.reference);
        }
        persist(directory, &index)?;
    }
    if let Some(intents) = active.get_mut(directory) {
        for removed in intents.values_mut() {
            removed.insert(reference.to_owned());
        }
    }
    Ok(())
}

fn name_from_session(
    directory: &Path,
    reference: &str,
    scope: BridgeMetadataScope,
) -> Result<(), Error> {
    let host = crate::hosts().get(scope.host)?;
    let token = SessionToken { handle: scope.session, epoch: scope.epoch };
    let revision = host.session_revision(token)?;
    let state = host.session_write_state(token)?;
    if state.dirty || state.needs_recovery {
        return Ok(());
    }
    let Some(title) = host.vault_name(token)? else { return Ok(()); };
    name(directory, reference, &title, Some((&host, token, revision)))
}

fn name(
    directory: &Path,
    reference: &str,
    title: &str,
    session: Option<(&CoreHost, SessionToken, u64)>,
) -> Result<(), Error> {
    let title = title.trim();
    if title.is_empty() {
        return Ok(());
    }
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut index = load(directory)?.unwrap_or_default();
    let Some(entry) = index
        .entries
        .iter_mut()
        .find(|item| item.reference == reference)
    else {
        return Ok(());
    };
    if entry.title.as_deref() == Some(title) {
        return Ok(());
    }
    entry.title = Some(title.to_owned());
    if !valid(entry) {
        return Err(Error::InvalidArgument);
    }
    persist_guarded(directory, &index, session)
}

pub(crate) async fn retry_available_retirements<F, R>(directory: String, release: F)
where
    F: Fn(String) -> R,
    R: Future<Output = bool>,
{
    // Failed or unconfirmed cleanup stays in the durable journal.
    let _ = finish_retirements(Path::new(&directory), release).await;
}

pub(crate) async fn finish_retirements<F, R>(directory: &Path, release: F) -> Result<(), Error>
where
    F: Fn(String) -> R,
    R: std::future::Future<Output = bool>,
{
    let pending = {
        let _lock = lock(directory, "recent-vaults.lock")?;
        load(directory)?.unwrap_or_default().retired
    };
    for reference in pending {
        let Ok(_grant) = lock_grant(directory, &reference) else { continue; };
        {
            let _lock = lock(directory, "recent-vaults.lock")?;
            if !load(directory)?.unwrap_or_default().retired.contains(&reference) {
                continue;
            }
        }
        if !release(reference.clone()).await {
            continue;
        }
        // Record this receipt before waiting for another platform operation.
        let _lock = lock(directory, "recent-vaults.lock")?;
        let mut index = load(directory)?.unwrap_or_default();
        if let Some(position) = index.retired.iter().position(|item| *item == reference) {
            index.retired.remove(position);
            persist(directory, &index)?;
        }
    }
    Ok(())
}

fn stage_grant(directory: &Path, reference: &str) -> Result<(), Error> {
    if !valid_reference(reference) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut index = load(directory)?.unwrap_or_default();
    // Persist potential cleanup first. A crash after OS retention but
    // before index publication must still leave a reference to retire.
    if !index
        .entries
        .iter()
        .any(|entry| entry.reference == reference)
        && !index.retired.iter().any(|retired| retired == reference)
    {
        index.retired.push(reference.to_owned());
        persist(directory, &index)?;
    }
    Ok(())
}

pub(crate) async fn remember_with_grant<I, IF, F, RF>(
    directory: &Path,
    identify: I,
    retain: F,
    releases_grants: bool,
    format: Option<String>,
    recorded: impl FnOnce(&Entry) -> Result<(), Error>,
    intent: &RememberIntent,
) -> Result<Entry, Error>
where
    I: FnOnce() -> IF,
    IF: std::future::Future<Output = Option<String>>,
    F: FnOnce(Option<String>) -> RF,
    RF: std::future::Future<Output = Option<Entry>>,
{
    let expected = crate::app_preferences::wait_for_observation(identify())
        .await
        .ok_or(Error::StorageUnavailable)?;
    let grant_reference = expected.as_deref().filter(|_| releases_grants);
    if releases_grants && grant_reference.is_none() {
        return Err(Error::StorageUnavailable);
    }

    let _grant = grant_reference.map(|reference| lock_grant(directory, reference)).transpose()?;
    if let Some(reference) = expected.as_deref() {
        intent.check(reference)?;
    }
    // Reject a damaged current index before obtaining another system grant.
    read(directory, None)?;
    if let Some(reference) = grant_reference {
        stage_grant(directory, reference)?;
    }

    let mut entry = retain(grant_reference.map(str::to_owned)).await.ok_or(Error::StorageUnavailable)?;
    if expected.as_deref().is_some_and(|reference| reference != entry.reference) {
        // Journal an unexpected receipt without touching a reference still used by history.
        if releases_grants {
            stage_grant(directory, &entry.reference)?;
        }
        return Err(Error::Conflict);
    }
    if format.is_some() {
        entry.format = format;
    }
    commit_remember(directory, entry.clone(), releases_grants, Some(intent))?;
    // Title binding is optional metadata. Its failure cannot undo the record.
    let _ = recorded(&entry);
    Ok(entry)
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn remember_with_grant<I, IF, F, RF>(
        directory: &Path,
        identify: I,
        retain: F,
        releases_grants: bool,
        format: Option<String>,
        recorded: impl FnOnce(&Entry) -> Result<(), Error>,
    ) -> Result<Entry, Error>
    where
        I: FnOnce() -> IF,
        IF: Future<Output = Option<String>>,
        F: FnOnce(Option<String>) -> RF,
        RF: Future<Output = Option<Entry>>,
    {
        let intent = RememberIntent::begin(directory)?;
        super::remember_with_grant(directory, identify, retain, releases_grants, format, recorded, &intent).await
    }

    #[test]
    fn removing_a_recent_reference_rejects_only_the_older_matching_write() {
        use futures::{channel::oneshot, executor::block_on, join};
        use std::future::ready;

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        remember(directory, entry("removed", "Old.kdbx")).unwrap();
        let (started, entered) = oneshot::channel();
        let (resume, resumed) = oneshot::channel();
        let unrelated = RememberIntent::begin(directory).unwrap();
        let saving = remember_with_grant(
            directory,
            || ready(None),
            |_| async move {
                started.send(()).unwrap();
                resumed.await.unwrap();
                Some(entry("removed", "Delayed.kdbx"))
            },
            false,
            None,
            |_| panic!("a revoked write cannot publish title metadata"),
        );
        let removing = async {
            entered.await.unwrap();
            remove(directory, "removed", false).unwrap();
            commit_remember(directory, entry("other", "Other.kdbx"), false, Some(&unrelated)).unwrap();
            resume.send(()).unwrap();
        };
        let (result, ()) = block_on(async { join!(saving, removing) });
        assert!(matches!(result, Err(Error::StaleEpoch)));
        let entries = load(directory).unwrap().unwrap().entries;
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].reference, "other");

        let fresh = RememberIntent::begin(directory).unwrap();
        commit_remember(directory, entry("removed", "Fresh.kdbx"), false, Some(&fresh)).unwrap();
        assert_eq!(load(directory).unwrap().unwrap().entries[0].filename, "Fresh.kdbx");
    }

    #[test]
    fn removal_during_reference_observation_skips_system_grant_retention() {
        use futures::{channel::oneshot, executor::block_on, join};
        use std::future::Ready;

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        remember_with_cleanup(directory, entry("removed", "Old.kdbx"), true).unwrap();
        let (started, entered) = oneshot::channel();
        let (reply, observed) = oneshot::channel();
        let saving = remember_with_grant(
            directory,
            || async move {
                started.send(()).unwrap();
                observed.await.unwrap()
            },
            |_| -> Ready<Option<Entry>> { panic!("a revoked request cannot retain a grant") },
            true,
            None,
            |_| panic!("a revoked request cannot publish title metadata"),
        );
        let removing = async {
            entered.await.unwrap();
            remove(directory, "removed", true).unwrap();
            reply.send(Some("removed".to_owned())).unwrap();
        };
        let (result, ()) = block_on(async { join!(saving, removing) });
        assert!(matches!(result, Err(Error::StaleEpoch)));
        let index = load(directory).unwrap().unwrap();
        assert!(index.entries.is_empty());
        assert_eq!(index.retired, ["removed"]);
    }

    #[test]
    fn historical_formats_preserve_order_and_refuse_incomplete_android_import() {
        use crate::api::BridgeLegacyReferenceFormat::{ContentUris, LocalPaths};
        assert_eq!(legacy_references(LocalPaths, r#"["a",null,"","b"]"#).unwrap(), ["a","b"]);
        assert_eq!(legacy_references(ContentUris, r#"{"uri":"content://synthetic/a"}"#).unwrap(), ["content://synthetic/a"]);
        assert!(legacy_references(ContentUris, r#"[{"uri":"content://synthetic/a"},{}]"#).is_err());
    }

    #[cfg(windows)]
    #[test]
    fn private_index_rejects_a_file_symlink() {
        let root = tempfile::tempdir().unwrap();
        let target = root.path().join("synthetic.json");
        std::fs::write(&target, b"[]").unwrap();
        assert!(require_private_file(&private_options().open(&target).unwrap()).is_ok());

        let index = root.path().join(INDEX);
        match std::os::windows::fs::symlink_file(&target, index) {
            Ok(()) => {}
            Err(error) if error.raw_os_error() == Some(1314) => {
                eprintln!("skipped symlink assertion: Windows denied symlink creation");
                return;
            }
            Err(error) => panic!("could not create synthetic file symlink: {error}"),
        }
        assert!(matches!(load(root.path()), Err(Error::InvalidDatabase)));
    }

    fn entry(reference: &str, filename: &str) -> Entry {
        Entry {
            reference: reference.into(),
            filename: filename.into(),
            directory: None,
            title: None,
            format: None,
            read_only: false,
        }
    }

    #[test]
    fn recent_title_rejects_publication_with_a_retired_session() {
        use vault_application::{UnlockCredentials, VaultCodec, VaultDocument};
        use vault_domain::{CoreError, EntrySummary};

        struct NamedVault;
        impl VaultCodec for NamedVault {
            fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                Ok(Box::new(Self))
            }
        }
        impl VaultDocument for NamedVault {
            fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
                Ok((0, vec![]))
            }
            fn vault_name(&self) -> Option<&str> {
                Some("  Current title  ")
            }
        }
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        remember(directory, entry("recent", "Test.kdbx")).unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let credentials = || UnlockCredentials { password: Some("synthetic"), keyfile: None };
        let source = || {
            let id = host.source_create().unwrap();
            host.source_read_publish(host.source_read_begin(id).unwrap(), b"synthetic").unwrap();
            id
        };
        let adopted = source();
        bind_title_source(owner, adopted, directory, "recent").unwrap();
        let foreign = host.unlock_source(&NamedVault, source(), credentials()).unwrap();
        assert!(matches!(refresh_bound_title(owner, foreign), Err(Error::StaleEpoch)));
        assert!(load(directory).unwrap().unwrap().entries[0].title.is_none());
        let token = host.unlock_source(&NamedVault, adopted, credentials()).unwrap();
        refresh_bound_title(owner, token).unwrap();
        let revision = host.session_revision(token).unwrap();
        host.lock(token.handle).unwrap();
        assert!(matches!(name(directory, "recent", "Stale title", Some((&host, token, revision))), Err(Error::StaleEpoch)));
        crate::destroy_host(owner).unwrap();
        name(directory, "recent", "  ", None).unwrap();
        let index = load(directory).unwrap().unwrap();
        assert_eq!(index.entries[0].title.as_deref(), Some("Current title"));
    }

    #[test]
    fn missing_legacy_reply_does_not_hide_a_concurrent_recent_commit() {
        use futures::{channel::oneshot, executor::block_on, join};

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let (requested, entered) = oneshot::channel();
        let (reply, observed) = oneshot::channel();
        let reading = read_with_legacy(directory, || {
            requested.send(()).unwrap();
            async move { observed.await.unwrap() }
        });
        let saving = async {
            entered.await.unwrap();
            remember(directory, entry("recent-new", "New.kdbx")).unwrap();
            reply.send(None).unwrap();
        };
        let (result, ()) = block_on(async { join!(reading, saving) });
        let entries = result.unwrap().unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].reference, "recent-new");
    }

    #[test]
    fn retiring_the_title_source_does_not_fail_a_committed_recent_record() {
        use futures::executor::block_on;
        use std::future::ready;

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let saved = block_on(remember_with_grant(
            directory,
            || ready(None),
            |_| ready(Some(entry("recent", "Synthetic.kdbx"))),
            false,
            None,
            |_| Err(Error::StaleEpoch),
        ))
        .unwrap();
        assert_eq!(saved.reference, "recent");
        assert_eq!(load(directory).unwrap().unwrap().entries[0].reference, saved.reference);
    }

    #[test]
    fn a_pending_reference_observation_does_not_own_the_grant_queue() {
        use futures::{channel::oneshot, executor::block_on, join};
        use std::{cell::RefCell, future::ready};

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let (requested, entered) = oneshot::channel();
        let (reply, observed) = oneshot::channel::<Option<String>>();
        let observation = RefCell::new(Some((requested, observed)));
        let interrupted = remember_with_grant(
            directory,
            || {
                let (requested, observed) = observation.borrow_mut().take().unwrap();
                requested.send(()).unwrap();
                async move { observed.await.unwrap() }
            },
            |_| -> std::future::Ready<Option<Entry>> {
                panic!("retain must not run without an identified reference")
            },
            true,
            None,
            |_| Ok(()),
        );
        let independent = async {
            entered.await.unwrap();
            remember_with_grant(
                directory,
                || ready(None),
                |expected| {
                    assert_eq!(expected, None);
                    ready(Some(entry("usable", "New.kdbx")))
                },
                false,
                None,
                |_| Ok(()),
            )
            .await
            .unwrap();
            reply.send(None).unwrap();
        };
        let (result, ()) = block_on(async { join!(interrupted, independent) });
        assert!(matches!(result, Err(Error::StorageUnavailable)));
        let index = load(directory).unwrap().unwrap();
        assert_eq!(index.entries[0].reference, "usable");
        assert!(index.retired.is_empty());
    }

    #[cfg(windows)]
    #[test]
    fn reopening_a_windows_vault_merges_legacy_spelling_and_keeps_the_title() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("synthetic.kdbx");
        std::fs::write(&path, b"synthetic recent file").unwrap();
        let case_alias = root.path().join("SYNTHETIC.KDBX");
        let alias = if case_alias.exists() {
            &case_alias
        } else {
            &path
        };
        let old_reference = alias.to_str().unwrap().replace('\\', "/");
        assert_ne!(old_reference, path.to_str().unwrap());
        let mut previous = entry(&old_reference, "SYNTHETIC.KDBX");
        previous.title = Some("Synthetic title".into());
        read(root.path(), Some(vec![previous])).unwrap();
        remember(root.path(), entry(path.to_str().unwrap(), "synthetic.kdbx")).unwrap();
        let entries = read(root.path(), None).unwrap().unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].reference, path.to_str().unwrap());
        assert_eq!(entries[0].title.as_deref(), Some("Synthetic title"));
    }

    #[test]
    fn removes_one_file_reference_and_persists_empty_history() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        let legacy = || Some(vec![entry("one", "Same.kdbx"), entry("two", "Same.kdbx")]);
        read(root, legacy()).unwrap();
        remove(root, "one", false).unwrap();
        remove(root, "one", false).unwrap();
        let remaining = read(root, None).unwrap().unwrap();
        assert_eq!(remaining.len(), 1);
        assert_eq!(remaining[0].reference, "two");
        remove(root, "two", false).unwrap();
        assert!(read(root, legacy()).unwrap().unwrap().is_empty());
    }

    #[test]
    fn records_grant_retirement_with_removal_and_cancels_it_on_retain() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        stage_grant(path, "not-yet-retained").unwrap();
        assert_eq!(load(path).unwrap().unwrap().retired, ["not-yet-retained"]);
        remember_with_cleanup(path, entry("not-yet-retained", "Test.kdbx"), true).unwrap();
        assert!(load(path).unwrap().unwrap().retired.is_empty());

        remember_with_cleanup(path, entry("one", "Same.kdbx"), true).unwrap();
        remove(path, "not-yet-retained", false).unwrap();
        remove(path, "one", true).unwrap();
        let reopened = load(path).unwrap().unwrap();
        assert!(reopened.entries.is_empty());
        assert_eq!(reopened.retired, ["one"]);

        remember_with_cleanup(path, entry("one", "Same.kdbx"), true).unwrap();
        let reopened = load(path).unwrap().unwrap();
        assert!(reopened.retired.is_empty());
        assert_eq!(reopened.entries[0].reference, "one");
    }

    #[test]
    fn records_a_new_entry_without_waiting_for_an_old_grant() {
        use futures::{executor::block_on, poll};
        use std::{future::{pending, ready}, pin::pin, task::Poll};

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        remember_with_cleanup(directory, entry("old", "Old.kdbx"), true).unwrap();
        remove(directory, "old", true).unwrap();
        block_on(async {
            let mut cleanup = pin!(finish_retirements(directory, |reference| {
                assert_eq!(reference, "old");
                pending::<bool>()
            }));
            assert!(poll!(cleanup.as_mut()).is_pending());
            let mut unrelated = pin!(remember_with_grant(
                directory,
                || ready(Some("new".into())),
                |expected| {
                    assert_eq!(expected.as_deref(), Some("new"));
                    ready(Some(entry("new", "New.kdbx")))
                },
                true,
                None,
                |entry| { assert_eq!(entry.reference, "new"); Ok(()) },
            ));
            assert!(matches!(poll!(unrelated.as_mut()), Poll::Ready(Ok(_))));
            let mut same = pin!(remember_with_grant(
                directory,
                || ready(Some("old".into())),
                |_| -> std::future::Ready<Option<Entry>> { panic!("an in-flight retirement owns this grant") },
                true,
                None,
                |_| Ok(()),
            ));
            assert!(matches!(poll!(same.as_mut()), Poll::Ready(Err(Error::StorageUnavailable))));
        });
        let index = load(directory).unwrap().unwrap();
        assert_eq!(index.entries[0].reference, "new");
        assert_eq!(index.retired, ["old"]);
    }

    #[test]
    fn mismatched_retention_retires_only_references_without_a_live_record() {
        use futures::executor::block_on;
        use std::{cell::RefCell, future::ready};

        for returned_is_live in [false, true] {
            let root = tempfile::tempdir().unwrap();
            let directory = root.path();
            if returned_is_live {
                remember(directory, entry("returned", "Existing.kdbx")).unwrap();
            }
            let released = RefCell::new(Vec::new());
            let result = block_on(remember_with_grant(
                directory,
                || ready(Some("expected".into())),
                |expected| {
                    assert_eq!(expected.as_deref(), Some("expected"));
                    ready(Some(entry("returned", "Candidate.kdbx")))
                },
                true,
                None,
                |_| Ok(()),
            ));
            assert!(matches!(result, Err(Error::Conflict)));
            block_on(finish_retirements(directory, |reference| {
                released.borrow_mut().push(reference);
                ready(false)
            })).unwrap();
            let index = load(directory).unwrap().unwrap();
            if returned_is_live {
                assert_eq!(index.entries[0].filename, "Existing.kdbx");
                assert_eq!(index.retired, ["expected"]);
            } else {
                assert!(index.entries.is_empty());
                assert_eq!(index.retired, ["expected", "returned"]);
            }
            assert_eq!(released.into_inner(), index.retired);
        }
    }

    #[test]
    fn failed_grant_release_retries_only_the_unconfirmed_reference() {
        use futures::executor::block_on;
        use std::{cell::RefCell, future::ready};

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        for reference in ["acknowledged", "pending"] {
            remember_with_cleanup(path, entry(reference, "Synthetic.kdbx"), true).unwrap();
            remove(path, reference, true).unwrap();
        }
        remember_with_cleanup(path, entry("active", "Synthetic.kdbx"), true).unwrap();
        block_on(finish_retirements(path, |reference| {
            if reference == "pending" {
                assert_eq!(load(path).unwrap().unwrap().retired, ["pending"]);
            }
            ready(reference == "acknowledged")
        }))
        .unwrap();
        assert_eq!(load(path).unwrap().unwrap().retired, ["pending"]);

        let released = RefCell::new(Vec::new());
        block_on(finish_retirements(path, |reference| {
            released.borrow_mut().push(reference);
            ready(true)
        }))
        .unwrap();
        let index = load(path).unwrap().unwrap();
        assert_eq!(released.into_inner(), ["pending"]);
        assert!(index.retired.is_empty());
        assert_eq!(index.entries[0].reference, "active");
    }

    #[test]
    fn imports_once_and_reopens_newest_distinct_references() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        assert!(read(root, None).unwrap().is_none());
        read(
            root,
            Some(vec![entry("one", "Same.kdbx"), entry("two", "Same.kdbx")]),
        )
        .unwrap();
        remember(root, entry("two", "Renamed.kdbx")).unwrap();
        let result = read(root, Some(vec![entry("old", "Other.kdbx")]))
            .unwrap()
            .unwrap();
        assert_eq!(
            result
                .iter()
                .map(|item| item.reference.as_str())
                .collect::<Vec<_>>(),
            ["two", "one"]
        );
        assert_eq!(result[0].filename, "Renamed.kdbx");
    }

    #[test]
    fn reads_old_index_and_updates_name_without_reordering() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        let mut file = private_options()
            .write(true)
            .create_new(true)
            .open(root.join(INDEX))
            .unwrap();
        file.write_all(br#"[{"reference":"a","filename":"a.kdbx","directory":null},{"reference":"b","filename":"b.kdbx","directory":null}]"#).unwrap();
        drop(file);
        name(root, "b", "Shared vault", None).unwrap();
        let entries = read(root, None).unwrap().unwrap();
        assert_eq!(entries[0].reference, "a");
        assert_eq!(entries[1].title.as_deref(), Some("Shared vault"));
        assert_eq!(entries[1].format, None);
        remember(root, entry("b", "b.kdbx")).unwrap();
        assert_eq!(
            read(root, None).unwrap().unwrap()[0].title.as_deref(),
            Some("Shared vault")
        );
    }

    #[test]
    fn retires_only_the_oldest_and_preserves_a_damaged_index() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        for index in 0..LIMIT {
            assert_eq!(
                remember(root, entry(&index.to_string(), "Same.kdbx")).unwrap(),
                None
            );
        }
        assert_eq!(
            remember(root, entry("latest", "Same.kdbx"))
                .unwrap()
                .as_deref(),
            Some("0")
        );
        assert_eq!(read(root, None).unwrap().unwrap().len(), LIMIT);
        std::fs::write(root.join(INDEX), "damaged").unwrap();
        assert_eq!(
            remember(root, entry("later", "Other.kdbx")),
            Err(Error::InvalidDatabase)
        );
        assert_eq!(
            std::fs::read_to_string(root.join(INDEX)).unwrap(),
            "damaged"
        );
    }

    #[cfg(windows)]
    #[test]
    fn an_index_reader_without_delete_sharing_does_not_lose_recent_vaults() {
        use std::os::windows::fs::OpenOptionsExt;

        const FILE_SHARE_READ: u32 = 1;
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        remember(root, entry("original", "Original.kdbx")).unwrap();
        let path = root.join(INDEX);
        let before = std::fs::read(&path).unwrap();
        let reader = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .open(&path)
            .unwrap();

        assert!(remember(root, entry("new", "New.kdbx")).is_err());
        assert_eq!(std::fs::read(&path).unwrap(), before);
        drop(reader);
        remember(root, entry("new", "New.kdbx")).unwrap();
        let entries = read(root, None).unwrap().unwrap();
        assert_eq!(entries[0].reference, "new");
        assert_eq!(entries[1].reference, "original");
    }
}
