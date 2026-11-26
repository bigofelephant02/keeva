//! Local app data for an authorized vault. Hosts only supply a private directory
//! and optional snapshots of their old stores.
use crate::{
    api::{
        BridgeFavoriteState as Favorites, BridgeMetadataScope,
        BridgeNavigationLocation as Location, BridgeReadError as Error,
    },
    app_preferences,
    recent_vaults::{lock, private_options, require_private_file},
};
use futures::future::BoxFuture;
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    fs::{self, File},
    io::{ErrorKind, Read, Write},
    path::Path,
    sync::{Arc, Mutex, OnceLock, Weak},
};
use vault_application::{CoreHost, NavigationWriteIntent, SessionToken};

const LIMIT: u64 = 512 * 1024;
const FAVORITES_LIMIT: usize = 4096;
const NAVIGATION: &str = "workspace-navigation-v1.json";
const FAVORITES_LOCK: &str = "workspace-metadata.lock";

pub(crate) struct Scope {
    host: Arc<CoreHost>,
    token: SessionToken,
    root: String,
    revision: u64,
}

pub(crate) enum MetadataPublication<'a> {
    Session(&'a Scope),
    Document(&'a Scope),
    Navigation(&'a Scope, &'a NavigationWrite),
}

impl Scope {
    fn open(request: BridgeMetadataScope) -> Result<Self, Error> {
        let host = crate::hosts().get(request.host)?;
        let token = SessionToken {
            handle: request.session,
            epoch: request.epoch,
        };
        let page = host.groups(token, 0, 1)?;
        let group = page
            .groups
            .into_iter()
            .find(|group| group.depth == 0 && group.parent.is_none())
            .ok_or(Error::InvalidDatabase)?;
        let root = group.id;
        if !valid_root(&root) {
            return Err(Error::InvalidDatabase);
        }
        Ok(Self {
            host,
            token,
            root,
            revision: page.revision,
        })
    }

    fn check(&self) -> Result<(), Error> {
        self.host.session_revision(self.token)?;
        Ok(())
    }

    fn check_revision(&self) -> Result<(), Error> {
        self.host
            .publish_session_metadata(self.token, Some(self.revision), || Ok(()))
    }
}

pub(crate) fn read<T: DeserializeOwned>(
    directory: &Path,
    name: &str,
    legacy: bool,
) -> Result<Option<T>, Error> {
    let file = match private_options().open(directory.join(name)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err(Error::Internal),
    };
    if legacy {
        if !file.metadata().map_err(|_| Error::Internal)?.is_file() {
            return Err(Error::InvalidDatabase);
        }
    } else {
        require_private_file(&file)?;
    }
    let mut bytes = Vec::new();
    file.take(LIMIT + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > LIMIT {
        return Err(Error::ResourceLimit);
    }
    serde_json::from_slice(&bytes)
        .map(Some)
        .map_err(|_| Error::InvalidDatabase)
}

pub(crate) fn persist(
    directory: &Path,
    name: &str,
    value: &impl Serialize,
    scope: Option<MetadataPublication<'_>>,
) -> Result<(), Error> {
    let bytes = serde_json::to_vec(value).map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > LIMIT {
        return Err(Error::ResourceLimit);
    }
    let mut staged = tempfile::NamedTempFile::new_in(directory).map_err(|_| Error::Internal)?;
    staged.write_all(&bytes).map_err(|_| Error::Internal)?;
    staged.as_file().sync_all().map_err(|_| Error::Internal)?;
    let publish = || {
        staged
            .persist(directory.join(name))
            .map(|_| ())
            .map_err(|_| Error::Internal)
    };
    match scope {
        Some(MetadataPublication::Session(scope)) => {
            scope
                .host
                .publish_session_metadata(scope.token, None, publish)?;
        }
        Some(MetadataPublication::Document(scope)) => {
            scope
                .host
                .publish_session_metadata(scope.token, Some(scope.revision), publish)?;
        }
        Some(MetadataPublication::Navigation(scope, write)) => {
            write.publish(scope, publish)?;
        }
        None => publish()?,
    }
    sync_metadata_directory(directory)
}

fn sync_metadata_directory(_directory: &Path) -> Result<(), Error> {
    #[cfg(unix)]
    File::open(_directory)
        .and_then(|directory| directory.sync_all())
        .map_err(|_| Error::Internal)?;
    Ok(())
}

fn valid_root(root: &str) -> bool {
    root.len() == 36
        && root.bytes().enumerate().all(|(index, byte)| match index {
            8 | 13 | 18 | 23 => byte == b'-',
            _ => byte.is_ascii_hexdigit(),
        })
}

fn clear_legacy_navigation(directory: &Path) -> Result<(), Error> {
    for entry in fs::read_dir(directory).map_err(|_| Error::Internal)? {
        let entry = entry.map_err(|_| Error::Internal)?;
        let name = entry.file_name();
        if name
            .to_str()
            .and_then(|name| name.strip_suffix(".navigation.json"))
            .is_some_and(valid_root)
            && entry.file_type().map_err(|_| Error::Internal)?.is_file()
        {
            fs::remove_file(entry.path()).map_err(|_| Error::Internal)?;
        }
    }
    Ok(())
}

pub(crate) fn clear_obsolete_navigation(directory: &Path) -> Result<(), Error> {
    clear_legacy_navigation(directory)?;
    match fs::remove_file(directory.join(NAVIGATION)) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        Err(_) => Err(Error::Internal),
    }
}

fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && !id.contains('\0')
}

fn normalize(state: &mut Favorites) {
    let mut seen = HashSet::new();
    state
        .favorites
        .retain(|id| valid_id(id) && seen.insert(id.clone()));
    state.favorites.truncate(FAVORITES_LIMIT);
}

fn toggle_favorite(state: &mut Favorites, id: String) -> Result<(), Error> {
    if !valid_id(&id) {
        return Err(Error::InvalidArgument);
    }
    if let Some(index) = state.favorites.iter().position(|old| *old == id) {
        state.favorites.remove(index);
    } else {
        if state.favorites.len() >= FAVORITES_LIMIT {
            return Err(Error::ResourceLimit);
        }
        state.favorites.push(id);
    }
    state.version = state.version.checked_add(1).ok_or(Error::ResourceLimit)?;
    Ok(())
}

pub(crate) fn select_legacy_favorites(
    load: impl Fn(u32) -> Result<Option<Vec<u8>>, crate::Status>,
) -> Result<Favorites, crate::Status> {
    use crate::Status;
    if let Some(current) = load(2)? {
        let state: Favorites =
            serde_json::from_slice(&current).map_err(|_| Status::InvalidArgument)?;
        if state.version > i64::MAX as u64 {
            return Err(Status::InvalidArgument);
        }
        return Ok(state);
    }
    let favorites = load(1)?
        .map(|data| serde_json::from_slice(&data).map_err(|_| Status::InvalidArgument))
        .transpose()?
        .unwrap_or_default();
    Ok(Favorites {
        version: 0,
        favorites,
    })
}

/// The legacy adapter is consulted only when neither Rust storage nor its
/// on-disk predecessor has a record. Recheck after the adapter returns.
pub(crate) async fn favorite_command(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
    toggle: Option<String>,
) -> Result<Favorites, Error> {
    favorite_snapshot(directory, request, legacy, toggle)
        .await
        .map(|(state, _lock)| state)
}

/// Keep the storage lock through a synchronous projection of this snapshot.
pub(crate) async fn project_favorites<T>(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
    project: impl FnOnce(&Favorites) -> Result<T, Error>,
) -> Result<T, Error> {
    let (state, _guard) = favorite_snapshot(directory, request, legacy, None).await?;
    project(&state)
}

// Legacy observation takes place between lock acquisitions.
async fn favorite_snapshot(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
    toggle: Option<String>,
) -> Result<(Favorites, File), Error> {
    if let Some(state) = favorites(directory, request.clone(), None, toggle.as_deref())? {
        return Ok(state);
    }
    let payload = app_preferences::wait_for_observation(legacy())
        .await
        .flatten();
    if let Some(state) = favorites(directory, request.clone(), None, toggle.as_deref())? {
        return Ok(state);
    }
    let payload = payload.ok_or(Error::StorageUnavailable)?;
    if payload.len() as u64 > LIMIT {
        return Err(Error::ResourceLimit);
    }
    let legacy: Option<Favorites> =
        serde_json::from_str(&payload).map_err(|_| Error::InvalidDatabase)?;
    let legacy = legacy.unwrap_or(Favorites {
        version: 0,
        favorites: Vec::new(),
    });
    favorites(directory, request, Some(legacy), toggle.as_deref())?.ok_or(Error::Internal)
}

fn favorites(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: Option<Favorites>,
    toggle: Option<&str>,
) -> Result<Option<(Favorites, File)>, Error> {
    let scope = Scope::open(request)?;
    let guard = lock(directory, FAVORITES_LOCK)?;
    let name = format!("workspace-favorites-{}.json", scope.root);
    let stored = read(directory, &name, false)?;
    let needs_import = stored.is_none();
    let mut state = match stored {
        Some(state) => state,
        None => {
            let old_name = format!("{}.json", scope.root);
            let Some(mut state) = read(directory, &old_name, true)?.or(legacy) else {
                return Ok(None);
            };
            normalize(&mut state);
            state
        }
    };
    let mutate = toggle.is_some();
    if let Some(id) = toggle {
        toggle_favorite(&mut state, id.to_owned())?
    }
    if needs_import || mutate {
        persist(
            directory,
            &name,
            &state,
            Some(MetadataPublication::Session(&scope)),
        )?;
    }
    scope.check()?;
    Ok(Some((state, guard)))
}

#[derive(Serialize, Deserialize)]
pub(crate) struct Navigation {
    enabled: bool,
    import_legacy: bool,
    records: Vec<(String, Location)>,
    imported: BTreeSet<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    policy_change: Option<NavigationPolicyChange>,
}

/// An intent exists only in the process that created it. Tag the ordering
/// witness so a previous application's handles cannot reject new writes.
#[derive(Clone, PartialEq, Eq, Deserialize, Serialize)]
struct NavigationPolicyChange {
    process: [u8; 16],
    cutoff: u64,
}

fn navigation_process() -> Result<[u8; 16], Error> {
    static PROCESS: OnceLock<[u8; 16]> = OnceLock::new();
    if let Some(id) = PROCESS.get() {
        return Ok(*id);
    }
    let mut id = [0; 16];
    getrandom::fill(&mut id).map_err(|_| Error::Internal)?;
    Ok(*PROCESS.get_or_init(|| id))
}

impl Navigation {
    pub(crate) fn cleared(enabled: bool) -> Result<Self, Error> {
        Ok(Self {
            enabled,
            import_legacy: false,
            policy_change: Some(NavigationPolicyChange {
                process: navigation_process()?,
                cutoff: vault_application::allocate_handle()?,
            }),
            ..Self::default()
        })
    }
}

impl Default for Navigation {
    fn default() -> Self {
        Self {
            enabled: true,
            import_legacy: true,
            records: Vec::new(),
            imported: BTreeSet::new(),
            policy_change: None,
        }
    }
}

/// Select the current file's location from the retired macOS preference.
pub(crate) fn select_legacy_navigation(
    payload: &[u8],
    source: &[u8; 32],
) -> Result<Option<Location>, Error> {
    use base64::{Engine, engine::general_purpose::STANDARD};
    #[derive(Deserialize)]
    struct LegacyLocation {
        source: String,
        location: Location,
    }
    let records: Vec<LegacyLocation> =
        serde_json::from_slice(payload).map_err(|_| Error::InvalidDatabase)?;
    let mut selected = None;
    for record in records {
        let identity = STANDARD
            .decode(record.source)
            .map_err(|_| Error::InvalidDatabase)?;
        if selected.is_none() && identity.as_slice() == source {
            selected = Some(record.location);
        }
    }
    Ok(selected)
}

fn valid_location(location: &Location) -> bool {
    match (location.section.as_str(), &location.group) {
        ("all" | "favorites", None) => true,
        ("group", Some(group)) => valid_id(group),
        _ => false,
    }
}

fn resolve_location(scope: &Scope, mut location: Location) -> Result<Location, Error> {
    if let Some(group) = location.group.as_ref() {
        let mut offset = 0;
        let mut found = false;
        loop {
            let page = scope.host.groups(scope.token, offset, 100)?;
            if page.revision != scope.revision {
                return Err(Error::Conflict);
            }
            found |= page.groups.iter().any(|item| &item.id == group);
            offset += page.groups.len() as u64;
            if found || offset >= page.total {
                break;
            }
            if page.groups.is_empty() {
                return Err(Error::InvalidDatabase);
            }
        }
        if !found {
            location = Location {
                section: "all".into(),
                group: None,
            };
        }
    }
    Ok(location)
}

#[derive(PartialEq, Eq)]
struct NavigationSnapshot {
    location: Location,
    policy_change: Option<NavigationPolicyChange>,
    revision: u64,
}

enum NavigationRead {
    NeedLegacy,
    Value(Option<NavigationSnapshot>),
}

enum NavigationCommand<'a> {
    Read(Option<Option<Location>>),
    Confirm,
    Write(&'a NavigationWrite),
}

async fn read_navigation(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
) -> Result<Option<NavigationSnapshot>, Error> {
    match navigation(directory, request.clone(), NavigationCommand::Read(None))? {
        NavigationRead::Value(location) => Ok(location),
        NavigationRead::NeedLegacy => {
            let payload = app_preferences::wait_for_observation(legacy())
                .await
                .flatten();
            if let NavigationRead::Value(location) =
                navigation(directory, request.clone(), NavigationCommand::Read(None))?
            {
                return Ok(location);
            }
            let payload = payload.ok_or(Error::StorageUnavailable)?;
            if payload.len() as u64 > LIMIT {
                return Err(Error::ResourceLimit);
            }
            let legacy = serde_json::from_str::<Option<Location>>(&payload)
                .map_err(|_| Error::InvalidDatabase)?;
            match navigation(directory, request, NavigationCommand::Read(Some(legacy)))? {
                NavigationRead::Value(location) => Ok(location),
                NavigationRead::NeedLegacy => Err(Error::Internal),
            }
        }
    }
}

pub(crate) async fn restore_navigation<P>(
    directory: &Path,
    request: BridgeMetadataScope,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
    prepare: impl FnOnce(Location) -> P,
) -> Result<Option<Location>, Error>
where
    P: std::future::Future<Output = Option<bool>>,
{
    let order = navigation_order(Scope::open(request.clone())?.root)?;
    let observed = navigation_sequence(&order)?;
    let Some(candidate) = read_navigation(directory, request.clone(), legacy).await? else {
        return Ok(None);
    };
    if navigation_sequence(&order)? != observed {
        return Ok(None);
    }
    // An absent reply is a presentation failure. Only surface it while the
    // same candidate is still authoritative.
    let prepared = prepare(candidate.location.clone()).await;
    if prepared == Some(false) {
        return Ok(None);
    }
    match navigation(directory, request, NavigationCommand::Confirm)? {
        NavigationRead::Value(Some(current))
            if current == candidate && navigation_sequence(&order)? == observed =>
        {
            match prepared {
                Some(true) => Ok(Some(current.location)),
                _ => Err(Error::StorageUnavailable),
            }
        }
        _ => Ok(None),
    }
}

fn navigation_sequence(order: &Mutex<u64>) -> Result<u64, Error> {
    order
        .lock()
        .map(|sequence| *sequence)
        .map_err(|_| Error::Internal)
}

pub(crate) struct NavigationWrite {
    request: BridgeMetadataScope,
    location: Location,
    write: NavigationWriteIntent,
    latest: Arc<Mutex<u64>>,
}

impl NavigationWrite {
    fn publish(
        &self,
        scope: &Scope,
        publish: impl FnOnce() -> Result<(), Error>,
    ) -> Result<(), Error> {
        let latest = self.latest.lock().map_err(|_| Error::Internal)?;
        if *latest != self.write.sequence() {
            return Err(Error::Conflict);
        }
        scope.host.publish_navigation_metadata(&self.write, publish)
    }
}

fn navigation_order(root: String) -> Result<Arc<Mutex<u64>>, Error> {
    // Only outstanding requests need to remember which intent superseded them.
    static ROOTS: OnceLock<Mutex<HashMap<String, Weak<Mutex<u64>>>>> = OnceLock::new();
    let mut roots = ROOTS
        .get_or_init(Mutex::default)
        .lock()
        .map_err(|_| Error::Internal)?;
    roots.retain(|_, latest| latest.strong_count() != 0);
    let latest = roots.get(&root).and_then(Weak::upgrade).unwrap_or_else(|| {
        let latest = Arc::new(Mutex::new(0));
        roots.insert(root, Arc::downgrade(&latest));
        latest
    });
    Ok(latest)
}

pub(crate) fn prepare_navigation(
    request: BridgeMetadataScope,
    location: Location,
) -> Result<NavigationWrite, Error> {
    if !valid_location(&location) {
        return Err(Error::InvalidArgument);
    }
    let scope = Scope::open(request.clone())?;
    let latest = navigation_order(scope.root)?;
    let mut version = latest.lock().map_err(|_| Error::Internal)?;
    let write = scope.host.begin_navigation_write(scope.token)?;
    *version = write.sequence();
    drop(version);
    Ok(NavigationWrite {
        request,
        location,
        write,
        latest,
    })
}

pub(crate) fn write_navigation(directory: &Path, intent: &NavigationWrite) -> Result<(), Error> {
    navigation(
        directory,
        intent.request.clone(),
        NavigationCommand::Write(intent),
    )
    .map(|_| ())
}

fn navigation(
    directory: &Path,
    request: BridgeMetadataScope,
    command: NavigationCommand<'_>,
) -> Result<NavigationRead, Error> {
    let scope = Scope::open(request)?;
    // The preference lock also protects the navigation index and its migration.
    let _preferences = lock(directory, app_preferences::LOCK)?;
    let mut preferences = app_preferences::read_stored(directory)?.ok_or(Error::NotFound)?;
    if !preferences.value.restore_navigation {
        scope.check_revision()?;
        return Ok(NavigationRead::Value(None));
    }
    let has_current_index = preferences.navigation.is_some();
    let mut index = match preferences.navigation.take() {
        Some(index) => index,
        None => read(directory, NAVIGATION, false)?.unwrap_or_default(),
    };
    if let (NavigationCommand::Write(intent), Some(change)) = (&command, &index.policy_change)
        && change.process == navigation_process()?
        && intent.write.sequence() < change.cutoff
    {
        return Err(Error::Conflict);
    }
    let was_enabled = index.enabled;
    index.enabled = true;
    let current = index
        .records
        .iter()
        .find(|(root, _)| *root == scope.root)
        .map(|(_, location)| location.clone());
    let can_import =
        current.is_none() && index.import_legacy && !index.imported.contains(&scope.root);
    let next = if let NavigationCommand::Read(legacy) = &command
        && can_import
    {
        let old = format!("{}.navigation.json", scope.root);
        let stored = read::<Location>(directory, &old, true)?;
        if stored.is_none() && legacy.is_none() {
            scope.check_revision()?;
            return Ok(NavigationRead::NeedLegacy);
        }
        stored
            .or_else(|| legacy.clone().flatten())
            .map(|mut location| {
                if location.section == "recent" && location.group.is_none() {
                    location.section = "all".into();
                }
                location
            })
            .filter(valid_location)
    } else {
        match &command {
            NavigationCommand::Write(intent) => Some(intent.location.clone()),
            _ => None,
        }
    };
    if let Some(location) = next {
        if !valid_location(&location) {
            return Err(Error::InvalidArgument);
        }
        let location = resolve_location(&scope, location)?;
        let policy_change = index.policy_change.clone();
        if let NavigationCommand::Write(intent) = &command
            && has_current_index
            && was_enabled
            && !can_import
            && index
                .records
                .first()
                .is_some_and(|(root, saved)| root == &scope.root && saved == &location)
        {
            intent.publish(&scope, || Ok(()))?;
            // A previous publication may have returned before directory sync.
            sync_metadata_directory(directory)?;
            scope.check_revision()?;
            return Ok(NavigationRead::Value(Some(NavigationSnapshot {
                location,
                policy_change,
                revision: scope.revision,
            })));
        }
        index.records.retain(|(root, _)| *root != scope.root);
        index
            .records
            .insert(0, (scope.root.clone(), location.clone()));
        index.records.truncate(10);
        if can_import {
            index.imported.insert(scope.root.clone());
        }
        let witness = match command {
            NavigationCommand::Write(intent) => MetadataPublication::Navigation(&scope, intent),
            _ => MetadataPublication::Document(&scope),
        };
        preferences.navigation = Some(index);
        persist(
            directory,
            app_preferences::INDEX,
            &preferences,
            Some(witness),
        )?;
        scope.check_revision()?;
        return Ok(NavigationRead::Value(Some(NavigationSnapshot {
            location,
            policy_change,
            revision: scope.revision,
        })));
    }
    let policy_change = index.policy_change.clone();
    if can_import && matches!(command, NavigationCommand::Read(_)) {
        // A completed legacy lookup can establish that there is no usable
        // location. Only an unavailable observation returns before this point.
        index.imported.insert(scope.root.clone());
        preferences.navigation = Some(index);
        persist(
            directory,
            app_preferences::INDEX,
            &preferences,
            Some(MetadataPublication::Document(&scope)),
        )?;
    }
    let current = current
        .filter(valid_location)
        .map(|location| resolve_location(&scope, location))
        .transpose()?;
    scope.check_revision()?;
    Ok(NavigationRead::Value(current.map(|location| {
        NavigationSnapshot {
            location,
            policy_change,
            revision: scope.revision,
        }
    })))
}

pub(crate) fn set_navigation_enabled(
    directory: &Path,
    previous: bool,
    enabled: bool,
) -> Result<bool, Error> {
    let _preferences = lock(directory, app_preferences::LOCK)?;
    if let Some(stored) = app_preferences::read_stored(directory)? {
        let mut value = stored.value.clone();
        value.restore_navigation = enabled;
        return app_preferences::save_locked(directory, stored, value)
            .map(|update| update.clear_legacy_navigation);
    }
    let stored: Option<Navigation> = read(directory, NAVIGATION, false)?;
    if previous && enabled && stored.as_ref().is_none_or(|index| index.enabled) {
        return Ok(false);
    }
    let mut index = stored.unwrap_or_else(|| Navigation {
        import_legacy: false,
        ..Navigation::default()
    });
    let clear_legacy = !previous || !enabled;
    if clear_legacy {
        index = Navigation::cleared(enabled)?;
    } else {
        index.enabled = enabled;
    }
    persist(directory, NAVIGATION, &index, None)?;
    if clear_legacy {
        clear_legacy_navigation(directory)?;
    }
    Ok(clear_legacy)
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn restored_location(directory: &Path, scope: BridgeMetadataScope) -> Option<Location> {
        restore_navigation(
            directory,
            scope,
            || panic!("a persisted location needs no legacy observation"),
            |_| std::future::ready(Some(true)),
        )
        .await
        .unwrap()
    }

    fn synthetic_scope() -> BridgeMetadataScope {
        let [scope] = synthetic_scopes();
        scope
    }

    fn synthetic_scopes<const N: usize>() -> [BridgeMetadataScope; N] {
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let mut fixture = keepass::Database::new();
        fixture.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut bytes = Vec::new();
        fixture
            .save(
                &mut bytes,
                keepass::DatabaseKey::new().with_password("synthetic-metadata-only"),
            )
            .unwrap();
        std::array::from_fn(|_| {
            let token = host
                .unlock(&vault_kdbx::KdbxCodec, &bytes, "synthetic-metadata-only")
                .unwrap();
            BridgeMetadataScope {
                host: owner,
                session: token.handle,
                epoch: token.epoch,
            }
        })
    }

    #[test]
    fn newer_navigation_in_another_session_fences_delayed_writes_for_the_same_vault() {
        let [first, second] = synthetic_scopes();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        app_preferences::load(path, Some(r#"{"restoreNavigation":true}"#)).unwrap();
        let favorites = Location {
            section: "favorites".into(),
            group: None,
        };
        let original = prepare_navigation(second.clone(), favorites.clone()).unwrap();
        write_navigation(path, &original).unwrap();
        drop(original);
        let delayed = prepare_navigation(
            first.clone(),
            Location {
                section: "all".into(),
                group: None,
            },
        )
        .unwrap();
        let reaffirmed = prepare_navigation(second.clone(), favorites.clone()).unwrap();
        write_navigation(path, &reaffirmed).unwrap();
        drop(reaffirmed);
        assert_eq!(write_navigation(path, &delayed), Err(Error::Conflict));
        assert!(
            futures::executor::block_on(restored_location(path, first.clone()))
                == Some(favorites.clone())
        );
        let obsolete_restore = futures::executor::block_on(restore_navigation(
            path,
            first.clone(),
            || panic!("a persisted location needs no legacy observation"),
            |candidate| {
                assert!(candidate == favorites);
                let newer = prepare_navigation(second.clone(), candidate).unwrap();
                write_navigation(path, &newer).unwrap();
                std::future::ready(Some(true))
            },
        ))
        .unwrap();
        assert!(obsolete_restore.is_none());
        crate::api::close_document_host(first.host).unwrap();
    }

    #[test]
    fn favorites_projection_retains_the_shared_snapshot_lock() {
        let scope = synthetic_scope();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let competing = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create_new(true)
            .open(path.join(FAVORITES_LOCK))
            .unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            competing
                .set_permissions(fs::Permissions::from_mode(0o600))
                .unwrap();
        }
        futures::executor::block_on(project_favorites(
            path,
            scope.clone(),
            || {
                competing.try_lock().unwrap();
                competing.unlock().unwrap();
                Box::pin(std::future::ready(Some("null".into())))
            },
            |favorites| {
                assert!(favorites.favorites.is_empty());
                assert!(competing.try_lock().is_err());
                Ok(())
            },
        ))
        .unwrap();
        competing.try_lock().unwrap();
        competing.unlock().unwrap();
        crate::api::close_document_host(scope.host).unwrap();
    }

    #[test]
    fn pending_legacy_reads_cannot_block_or_reject_new_metadata() {
        use futures::{channel::oneshot, executor::block_on, join};
        use std::cell::RefCell;

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let scope = synthetic_scope();
        let owner = scope.host;
        let session = scope.session;
        block_on(async {
            let (requested, entered) = oneshot::channel();
            let (reply, pending) = oneshot::channel::<Option<String>>();
            let observation = RefCell::new(Some((requested, pending)));
            let update = favorite_command(
                directory,
                scope.clone(),
                || {
                    let (requested, pending) = observation.borrow_mut().take().unwrap();
                    requested.send(()).unwrap();
                    Box::pin(async move { pending.await.unwrap() })
                },
                Some("second".into()),
            );
            let first = async {
                entered.await.unwrap();
                favorite_command(
                    directory,
                    scope.clone(),
                    || Box::pin(std::future::ready(Some("null".into()))),
                    Some("first".into()),
                )
                .await
                .unwrap();
                reply.send(None).unwrap();
            };
            let (favorites, ()) = join!(update, first);
            assert_eq!(favorites.unwrap().favorites, ["first", "second"]);

            app_preferences::load(directory, Some(r#"{"restoreNavigation":true}"#)).unwrap();
            let (requested, entered) = oneshot::channel();
            let (reply, pending) = oneshot::channel::<Option<String>>();
            let observation = RefCell::new(Some((requested, pending)));
            let restored = read_navigation(directory, scope.clone(), || {
                let (requested, pending) = observation.borrow_mut().take().unwrap();
                requested.send(()).unwrap();
                Box::pin(async move { pending.await.unwrap() })
            });
            let location = Location {
                section: "favorites".into(),
                group: None,
            };
            let update = async {
                entered.await.unwrap();
                let write = prepare_navigation(scope.clone(), location.clone()).unwrap();
                write_navigation(directory, &write).unwrap();
                reply
                    .send(Some("invalid obsolete snapshot".into()))
                    .unwrap();
            };
            let (restored, ()) = join!(restored, update);
            assert!(restored.unwrap().map(|snapshot| snapshot.location) == Some(location.clone()));

            let all = Location {
                section: "all".into(),
                group: None,
            };
            let obsolete = prepare_navigation(scope.clone(), all.clone()).unwrap();
            let latest = prepare_navigation(scope.clone(), location.clone()).unwrap();
            assert_eq!(write_navigation(directory, &obsolete), Err(Error::Conflict));
            write_navigation(directory, &latest).unwrap();
            assert_eq!(write_navigation(directory, &obsolete), Err(Error::Conflict));
            assert_eq!(write_navigation(directory, &latest), Err(Error::Conflict));
            assert!(restored_location(directory, scope.clone()).await == Some(location));

            let pending = prepare_navigation(scope, all).unwrap();
            crate::hosts().get(owner).unwrap().lock(session).unwrap();
            assert!(write_navigation(directory, &pending).is_err());
        });
        crate::api::close_document_host(owner).unwrap();
    }

    #[test]
    fn favorites_are_unique_and_updates_are_versioned() {
        let mut state = Favorites {
            version: 7,
            favorites: vec!["a".into(), "a".into(), "".into()],
        };
        normalize(&mut state);
        toggle_favorite(&mut state, "b".into()).unwrap();
        assert_eq!(state.favorites, ["a", "b"]);
        toggle_favorite(&mut state, "a".into()).unwrap();
        assert_eq!(state.favorites, ["b"]);
        assert_eq!(state.version, 9);
    }

    #[test]
    fn disabling_navigation_clears_current_and_legacy_locations() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let root = "00000000-0000-0000-0000-000000000001";
        let legacy = path.join(format!("{root}.navigation.json"));
        let favorites = path.join(format!("{root}.json"));
        fs::write(&legacy, b"legacy navigation").unwrap();
        fs::write(&favorites, b"legacy favorites").unwrap();
        assert!(set_navigation_enabled(path, true, false).unwrap());
        assert!(!legacy.exists());
        assert!(favorites.exists());
        assert!(set_navigation_enabled(path, false, true).unwrap());
        let state: Navigation = read(path, NAVIGATION, false).unwrap().unwrap();
        assert!(state.enabled);
        assert!(!state.import_legacy);
        assert!(state.records.is_empty());
    }

    #[test]
    fn confirmed_absence_finishes_legacy_navigation_migration() {
        use futures::executor::block_on;
        use std::future::ready;

        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let scope = synthetic_scope();
        app_preferences::load(path, Some(r#"{"restoreNavigation":true}"#)).unwrap();

        let unavailable = block_on(restore_navigation(
            path,
            scope.clone(),
            || Box::pin(ready(None)),
            |_| ready(Some(true)),
        ));
        assert!(matches!(unavailable, Err(Error::StorageUnavailable)));

        let absent = block_on(restore_navigation(
            path,
            scope.clone(),
            || Box::pin(ready(Some("null".into()))),
            |_| -> std::future::Ready<Option<bool>> { panic!("no location to prepare") },
        ));
        assert!(matches!(absent, Ok(None)));
        assert!(block_on(restored_location(path, scope.clone())).is_none());
        crate::api::close_document_host(scope.host).unwrap();
    }

    #[test]
    fn invalid_persisted_navigation_never_reaches_ui_preparation() {
        use futures::executor::block_on;
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let scope = synthetic_scope();
        app_preferences::load(path, Some(r#"{"restoreNavigation":true}"#)).unwrap();
        let intent = prepare_navigation(
            scope.clone(),
            Location {
                section: "all".into(),
                group: None,
            },
        )
        .unwrap();
        write_navigation(path, &intent).unwrap();
        let mut preferences = app_preferences::read_stored(path).unwrap().unwrap();
        let record = &mut preferences.navigation.as_mut().unwrap().records[0].1;
        record.section = "unsupported".into();
        persist(path, app_preferences::INDEX, &preferences, None).unwrap();

        let restored = block_on(restore_navigation(
            path,
            scope.clone(),
            || panic!("a persisted location needs no legacy observation"),
            |_| -> std::future::Ready<Option<bool>> { panic!("invalid location reached the UI") },
        ))
        .unwrap();
        assert!(restored.is_none());
        crate::api::close_document_host(scope.host).unwrap();
    }

    #[test]
    fn identical_navigation_consumes_intent_without_replacing_the_index() {
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;

        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let scope = synthetic_scope();
        app_preferences::load(path, Some(r#"{"restoreNavigation":true}"#)).unwrap();
        let location = Location {
            section: "all".into(),
            group: None,
        };
        let first = prepare_navigation(scope.clone(), location.clone()).unwrap();
        write_navigation(path, &first).unwrap();
        #[cfg(unix)]
        let index = path.join(app_preferences::INDEX);
        #[cfg(unix)]
        let original = File::open(&index).unwrap();

        let duplicate = prepare_navigation(scope.clone(), location).unwrap();
        write_navigation(path, &duplicate).unwrap();
        #[cfg(unix)]
        assert_eq!(
            fs::metadata(&index).unwrap().ino(),
            original.metadata().unwrap().ino()
        );
        assert_eq!(write_navigation(path, &duplicate), Err(Error::Conflict));

        let changed = prepare_navigation(
            scope.clone(),
            Location {
                section: "favorites".into(),
                group: None,
            },
        )
        .unwrap();
        write_navigation(path, &changed).unwrap();
        #[cfg(unix)]
        assert_ne!(
            fs::metadata(&index).unwrap().ino(),
            original.metadata().unwrap().ino()
        );
        crate::api::close_document_host(scope.host).unwrap();
    }

    #[test]
    fn reenabled_navigation_rejects_intents_from_before_the_policy_change() {
        use futures::executor::block_on;
        let scope = synthetic_scope();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        app_preferences::load(path, Some(r#"{"restoreNavigation":true}"#)).unwrap();
        let location = Location {
            section: "favorites".into(),
            group: None,
        };
        let saved = prepare_navigation(scope.clone(), location.clone()).unwrap();
        write_navigation(path, &saved).unwrap();
        let delayed = prepare_navigation(scope.clone(), location.clone()).unwrap();
        assert!(set_navigation_enabled(path, true, false).unwrap());
        write_navigation(path, &delayed).unwrap();
        let disabled = prepare_navigation(scope.clone(), location.clone()).unwrap();
        assert!(set_navigation_enabled(path, false, true).unwrap());
        assert_eq!(write_navigation(path, &delayed), Err(Error::Conflict));
        assert_eq!(write_navigation(path, &disabled), Err(Error::Conflict));
        assert!(block_on(restored_location(path, scope.clone())).is_none());

        let fresh = prepare_navigation(scope.clone(), location.clone()).unwrap();
        assert!(!set_navigation_enabled(path, true, true).unwrap());
        write_navigation(path, &fresh).unwrap();
        assert!(block_on(restored_location(path, scope.clone())) == Some(location.clone()));

        let prepare_failure = block_on(restore_navigation(
            path,
            scope.clone(),
            || panic!("a persisted location needs no legacy observation"),
            |_| std::future::ready(None),
        ));
        assert!(matches!(prepare_failure, Err(Error::StorageUnavailable)));

        for prepared in [Some(true), None] {
            let obsolete = block_on(restore_navigation(
                path,
                scope.clone(),
                || panic!("a persisted location needs no legacy observation"),
                |candidate| {
                    assert!(candidate == location);
                    assert!(set_navigation_enabled(path, true, false).unwrap());
                    assert!(set_navigation_enabled(path, false, true).unwrap());
                    let replacement = prepare_navigation(scope.clone(), candidate).unwrap();
                    write_navigation(path, &replacement).unwrap();
                    std::future::ready(prepared)
                },
            ))
            .unwrap();
            assert!(obsolete.is_none());
        }
        assert!(block_on(restored_location(path, scope.clone())) == Some(location));
        crate::api::close_document_host(scope.host).unwrap();
    }
}
