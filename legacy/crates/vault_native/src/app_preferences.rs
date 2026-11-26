use crate::{
    api::{
        BridgeAppPreferences as Preferences, BridgeAppPreferencesUpdate, BridgeIdleLockReadBudget,
        BridgePreferenceEffect, BridgePreferenceReadPurpose, BridgePreferenceSnapshot,
        BridgeReadError as Error, BridgeSafeSavePolicy,
    },
    interaction_policy::{CLIPBOARD_LIFETIMES, DEFAULT_CLIPBOARD_LIFETIME},
    recent_vaults::lock,
    workspace_metadata::{Navigation, clear_obsolete_navigation, persist, read},
};
use futures::{
    channel::oneshot,
    future::{BoxFuture, Either, FutureExt, Shared, select},
    lock::Mutex as AsyncMutex,
};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    future::Future,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, mpsc},
    task::Poll,
    time::Duration,
};

pub(crate) const INDEX: &str = "app-preferences-v1.json";
pub(crate) const LOCK: &str = "app-preferences.lock";
pub(crate) const IDLE_MINUTES: [u32; 6] = [1, 2, 5, 10, 15, 30];
pub(crate) const BACKUP_LIMITS: [u32; 4] = [1, 3, 6, 12];
pub(crate) static COMMANDS: AsyncMutex<PlatformEffects> = AsyncMutex::new(PlatformEffects::new());
const OBSERVATION_WAIT: Duration = Duration::from_secs(1);
const PLATFORM_EFFECT_WAIT: Duration = Duration::from_secs(1);

/// Bound read-only observations and notifications whose late completion cannot
/// modify platform resources. Dropping the guard stops the timer thread.
pub(crate) async fn wait_for_observation<T>(reply: impl Future<Output = T>) -> Option<T> {
    wait_for_reply(reply, OBSERVATION_WAIT).await
}

async fn wait_for_reply<T>(reply: impl Future<Output = T>, limit: Duration) -> Option<T> {
    futures::pin_mut!(reply);
    if let Poll::Ready(value) = futures::poll!(reply.as_mut()) {
        return Some(value);
    }
    let (expired, deadline) = oneshot::channel();
    let (guard, cancel) = mpsc::channel::<()>();
    std::thread::Builder::new()
        .spawn(move || {
            if cancel.recv_timeout(limit) == Err(mpsc::RecvTimeoutError::Timeout) {
                let _ = expired.send(());
            }
        })
        .ok()?;
    let result = match select(reply, deadline).await {
        Either::Left((value, _)) => Some(value),
        Either::Right(_) => None,
    };
    drop(guard);
    result
}

#[derive(Deserialize, Serialize)]
pub(crate) struct StoredPreferences {
    #[serde(flatten)]
    pub(crate) value: Preferences,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub(crate) navigation: Option<Navigation>,
    #[serde(default)]
    navigation_cleanup_pending: bool,
    #[serde(default)]
    effects: PendingEffects,
}

#[derive(Default, Deserialize, Serialize)]
struct PendingEffects {
    sequence: u64,
    clear_clipboard: Option<u64>,
    clear_legacy_navigation: Option<u64>,
}

impl PendingEffects {
    fn schedule(&mut self, clipboard: bool, legacy_navigation: bool) -> Result<(), Error> {
        if clipboard || legacy_navigation {
            self.sequence = self.sequence.checked_add(1).ok_or(Error::ResourceLimit)?;
            if clipboard {
                self.clear_clipboard = Some(self.sequence);
            }
            if legacy_navigation {
                self.clear_legacy_navigation = Some(self.sequence);
            }
        }
        Ok(())
    }

    fn pending(&self) -> impl Iterator<Item = (BridgePreferenceEffect, u64)> {
        [
            (BridgePreferenceEffect::ClearClipboard, self.clear_clipboard),
            (
                BridgePreferenceEffect::ClearLegacyNavigation,
                self.clear_legacy_navigation,
            ),
        ]
        .into_iter()
        .filter_map(|(effect, sequence)| sequence.map(|sequence| (effect, sequence)))
    }
}

/// Each read sees an atomic snapshot. Read-modify-write callers hold the preferences lock.
pub(crate) fn read_stored(directory: &Path) -> Result<Option<StoredPreferences>, Error> {
    let stored = read::<StoredPreferences>(directory, INDEX, false)?;
    if stored.as_ref().is_some_and(|stored| !valid(&stored.value)) {
        return Err(Error::InvalidDatabase);
    }
    Ok(stored)
}

pub(crate) fn read_save_policy(directory: &Path) -> Result<BridgeSafeSavePolicy, Error> {
    let _lock = lock(directory, LOCK)?;
    let value = read_stored(directory)?.ok_or(Error::NotFound)?.value;
    Ok(BridgeSafeSavePolicy {
        automatic_enabled: value.backup_enabled,
        retention_limit: value.backup_limit,
    })
}

pub(crate) fn idle_remaining_ms(directory: &Path, elapsed_ms: u32) -> u32 {
    // The record is replaced atomically. A lock-free reader sees a complete
    // snapshot and does not wait for settings or navigation writers.
    read_stored(directory)
        .ok()
        .flatten()
        .map_or(idle_lock_read_budget().unavailable_remaining_ms, |stored| {
            (stored.value.idle_minutes * 60_000).saturating_sub(elapsed_ms)
        })
}

pub(crate) fn idle_lock_read_budget() -> BridgeIdleLockReadBudget {
    // An unavailable policy cannot extend the life of an unlocked session.
    BridgeIdleLockReadBudget {
        max_wait_ms: 1000,
        unavailable_remaining_ms: 0,
    }
}

fn finish_navigation_cleanup(directory: &Path, stored: &mut StoredPreferences) {
    if stored.navigation_cleanup_pending && clear_obsolete_navigation(directory).is_ok() {
        stored.navigation_cleanup_pending = false;
        // A failed acknowledgement leaves the persisted cleanup available to retry.
        let _ = persist(directory, INDEX, stored, None);
    }
}

#[derive(Clone, Default)]
pub(crate) struct Presentation {
    presented: Arc<Mutex<Option<Preferences>>>,
}

pub(crate) struct PlatformEffects {
    active: BTreeMap<PathBuf, InFlightEffect>,
    wait: Duration,
}

struct InFlightEffect {
    operation: PlatformEffect,
    reply: Shared<BoxFuture<'static, bool>>,
    identity: Arc<()>,
    resume: Option<Resume>,
    watching: bool,
}

pub(crate) type ApplyEffect =
    Arc<dyn Fn(BridgePreferenceEffect, Preferences) -> BoxFuture<'static, bool> + Send + Sync>;

struct Resume {
    presentation: Presentation,
    apply: ApplyEffect,
    manages_clipboard: bool,
    presents_preferences: bool,
    has_legacy_navigation: bool,
}

struct Watch {
    identity: Arc<()>,
    reply: Shared<BoxFuture<'static, bool>>,
}

enum PlatformEffect {
    Cleanup(BridgePreferenceEffect, u64),
    Publish {
        presenter: Arc<Mutex<Option<Preferences>>>,
        value: Preferences,
    },
}

impl PlatformEffects {
    const fn new() -> Self {
        Self {
            active: BTreeMap::new(),
            wait: PLATFORM_EFFECT_WAIT,
        }
    }

    fn start(
        &mut self,
        directory: &Path,
        operation: PlatformEffect,
        reply: BoxFuture<'static, bool>,
    ) {
        self.active.insert(
            directory.to_owned(),
            InFlightEffect {
                operation,
                reply: reply.shared(),
                identity: Arc::new(()),
                resume: None,
                watching: false,
            },
        );
    }

    fn watch(&mut self, directory: &Path, resume: Resume) -> Option<Watch> {
        let active = self.active.get_mut(directory)?;
        // Use the latest presentation and transport if a subsequent request
        // arrived while the original platform call was still outstanding.
        active.resume = Some(resume);
        if active.watching {
            return None;
        }
        active.watching = true;
        Some(Watch {
            identity: active.identity.clone(),
            reply: active.reply.clone(),
        })
    }

    pub(crate) fn resume_after_reply(
        &mut self,
        directory: PathBuf,
        presentation: Presentation,
        apply: ApplyEffect,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Option<BoxFuture<'static, ()>> {
        let watch = self.watch(
            &directory,
            Resume {
                presentation,
                apply,
                manages_clipboard,
                presents_preferences,
                has_legacy_navigation,
            },
        )?;
        Some(Box::pin(resume_pending(&COMMANDS, directory, watch)))
    }
}

async fn resume_pending(
    commands: &AsyncMutex<PlatformEffects>,
    directory: PathBuf,
    mut watch: Watch,
) {
    loop {
        watch.reply.await;
        let mut effects = commands.lock().await;
        let Some(active) = effects
            .active
            .get_mut(&directory)
            .filter(|active| Arc::ptr_eq(&active.identity, &watch.identity))
        else {
            return;
        };
        let Some(mut resume) = active.resume.take() else {
            return;
        };
        let result = resume
            .presentation
            .flush(
                &directory,
                &mut effects,
                |effect, value| (resume.apply)(effect, value),
                resume.manages_clipboard,
                resume.presents_preferences,
                resume.has_legacy_navigation,
            )
            .await;
        if result.is_err() {
            // Leave the original in-flight operation available for a later
            // command to reconcile after the storage error is cleared.
            if let Some(active) = effects.active.get_mut(&directory) {
                active.watching = false;
            }
            return;
        }
        let Some(next) = effects.watch(&directory, resume) else {
            return;
        };
        watch = next;
    }
}

impl BridgePreferenceSnapshot {
    pub(crate) fn for_read(self, purpose: BridgePreferenceReadPurpose) -> Result<Self, Error> {
        match purpose {
            BridgePreferenceReadPurpose::Clipboard if !self.confirmed => {
                Err(Error::StorageUnavailable)
            }
            _ => Ok(self),
        }
    }
}

fn acknowledge(
    directory: &Path,
    effect: BridgePreferenceEffect,
    sequence: u64,
) -> Result<(), Error> {
    let _lock = lock(directory, LOCK)?;
    let mut stored = read_stored(directory)?.ok_or(Error::NotFound)?;
    let pending = match effect {
        BridgePreferenceEffect::ClearClipboard => &mut stored.effects.clear_clipboard,
        BridgePreferenceEffect::ClearLegacyNavigation => {
            &mut stored.effects.clear_legacy_navigation
        }
        BridgePreferenceEffect::Publish => return Err(Error::InvalidArgument),
    };
    if *pending == Some(sequence) {
        *pending = None;
        persist(directory, INDEX, &stored, None)?;
    }
    Ok(())
}

impl Presentation {
    pub(crate) async fn flush(
        &mut self,
        directory: &Path,
        effects: &mut PlatformEffects,
        mut apply: impl FnMut(BridgePreferenceEffect, Preferences) -> BoxFuture<'static, bool>,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<BridgePreferenceSnapshot, Error> {
        use BridgePreferenceEffect::*;
        let mut failed = Vec::new();
        let mut attempt_navigation_cleanup = true;
        loop {
            let stored = {
                let _lock = lock(directory, LOCK)?;
                let mut stored = read_stored(directory)?.ok_or(Error::NotFound)?;
                if attempt_navigation_cleanup {
                    finish_navigation_cleanup(directory, &mut stored);
                    attempt_navigation_cleanup = false;
                }
                stored
            };
            let value = stored.value;
            if let Some(in_flight) = effects.active.get(directory) {
                // Keep ownership of the original future after a timeout. No
                // replacement can reach the platform until this reply settles.
                let Some(confirmed) = wait_for_reply(in_flight.reply.clone(), effects.wait).await
                else {
                    return Ok(BridgePreferenceSnapshot {
                        value,
                        confirmed: false,
                    });
                };
                let settled = effects.active.remove(directory).ok_or(Error::Internal)?;
                match settled.operation {
                    PlatformEffect::Cleanup(effect, sequence) => {
                        if !confirmed || acknowledge(directory, effect, sequence).is_err() {
                            failed.push((effect, sequence));
                        }
                    }
                    PlatformEffect::Publish {
                        presenter,
                        value: published,
                    } => {
                        if confirmed {
                            *presenter.lock().map_err(|_| Error::Internal)? = Some(published);
                        } else if Arc::ptr_eq(&presenter, &self.presented) && published == value {
                            return Ok(BridgePreferenceSnapshot {
                                value,
                                confirmed: false,
                            });
                        }
                    }
                }
                continue;
            }
            if let Some((effect, sequence)) = stored
                .effects
                .pending()
                .find(|receipt| !failed.contains(receipt))
            {
                let supported = match effect {
                    ClearClipboard => manages_clipboard,
                    ClearLegacyNavigation => has_legacy_navigation,
                    Publish => false,
                };
                if supported {
                    effects.start(
                        directory,
                        PlatformEffect::Cleanup(effect, sequence),
                        apply(effect, value),
                    );
                } else if acknowledge(directory, effect, sequence).is_err() {
                    failed.push((effect, sequence));
                }
                continue;
            }
            if self.presented.lock().map_err(|_| Error::Internal)?.as_ref() == Some(&value) {
                return Ok(BridgePreferenceSnapshot {
                    value,
                    confirmed: stored.effects.pending().next().is_none(),
                });
            }
            if presents_preferences {
                let reply = apply(Publish, value.clone());
                effects.start(
                    directory,
                    PlatformEffect::Publish {
                        presenter: self.presented.clone(),
                        value,
                    },
                    reply,
                );
            } else {
                *self.presented.lock().map_err(|_| Error::Internal)? = Some(value);
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub(crate) async fn write(
        &mut self,
        directory: &Path,
        effects: &mut PlatformEffects,
        expected: Preferences,
        settings: Option<&crate::api::BridgePreferenceWriteIdentity>,
        committed: impl FnOnce() -> BoxFuture<'static, ()>,
        mut apply: impl FnMut(BridgePreferenceEffect, Preferences) -> BoxFuture<'static, bool>,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<Preferences, Error> {
        let (saved, observed) = commit(directory, &expected, settings)?;
        // Once committed, finish the store's pending effects even if the
        // originating window has closed. Its reply is fenced separately.
        if observed {
            let _ = wait_for_observation(committed()).await;
        }
        let attempts = if saved { 2 } else { 1 };
        for _ in 0..attempts {
            let publication = self
                .flush(
                    directory,
                    effects,
                    &mut apply,
                    manages_clipboard,
                    presents_preferences,
                    has_legacy_navigation,
                )
                .await;
            match publication {
                Ok(publication) if publication.value != expected => {
                    return Err(Error::StorageUnavailable);
                }
                Ok(publication) if publication.confirmed => {
                    if let Some(identity) = settings {
                        if !observed {
                            return Err(Error::StorageUnavailable);
                        }
                        crate::settings_flow::confirm_preference_publication(identity)?;
                    }
                    return Ok(publication.value);
                }
                _ => {}
            }
        }
        Err(Error::StorageUnavailable)
    }
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            appearance: "system".into(),
            list_density: "standard".into(),
            idle_minutes: 5,
            clipboard_seconds: DEFAULT_CLIPBOARD_LIFETIME,
            restore_recent_vault: true,
            restore_navigation: false,
            backup_enabled: true,
            backup_limit: 12,
        }
    }
}

pub(crate) fn valid(value: &Preferences) -> bool {
    matches!(value.appearance.as_str(), "system" | "light" | "dark")
        && matches!(value.list_density.as_str(), "standard" | "compact")
        && IDLE_MINUTES.contains(&value.idle_minutes)
        && CLIPBOARD_LIFETIMES.contains(&value.clipboard_seconds)
        && BACKUP_LIMITS.contains(&value.backup_limit)
}

pub(crate) fn load(directory: &Path, legacy: Option<&str>) -> Result<Option<Preferences>, Error> {
    let _lock = lock(directory, LOCK)?;
    if let Some(stored) = read_stored(directory)? {
        return Ok(Some(stored.value));
    }
    let Some(legacy) = legacy else {
        return Ok(None);
    };
    if legacy.len() > 4096 {
        return Err(Error::ResourceLimit);
    }
    let value: Preferences = serde_json::from_str(legacy).map_err(|_| Error::InvalidDatabase)?;
    if !valid(&value) {
        return Err(Error::InvalidDatabase);
    }
    persist(directory, INDEX, &value, None)?;
    Ok(Some(value))
}

pub(crate) async fn ensure_loaded<F: Future<Output = Option<String>>>(
    directory: &Path,
    legacy: impl FnOnce() -> F,
) -> Result<(), Error> {
    if load(directory, None)?.is_some() {
        return Ok(());
    }
    let legacy = wait_for_observation(legacy()).await.flatten();
    // A different process may have initialized the durable store while the
    // legacy provider was outstanding. Consult the store even without a reply.
    load(directory, legacy.as_deref())?
        .map(drop)
        .ok_or(Error::StorageUnavailable)
}

fn commit(
    directory: &Path,
    expected: &Preferences,
    settings: Option<&crate::api::BridgePreferenceWriteIdentity>,
) -> Result<(bool, bool), Error> {
    if !valid(expected) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, LOCK)?;
    let publish = || {
        let saved = read_stored(directory)
            .and_then(|stored| {
                let mut stored = stored.ok_or(Error::NotFound)?;
                persist_update_locked(directory, &mut stored, expected.clone())
            })
            .is_ok();
        // A failed write can have published before losing its receipt. Read
        // under the same file lock, without submitting the change twice.
        let observed = saved
            || read_stored(directory)
                .is_ok_and(|stored| stored.is_some_and(|stored| stored.value == *expected));
        (saved, observed)
    };
    match settings {
        Some(identity) => {
            crate::settings_flow::commit_preference_write(identity, expected, publish)
        }
        None => Ok(publish()),
    }
}

#[cfg(test)]
fn save(directory: &Path, value: Preferences) -> Result<BridgeAppPreferencesUpdate, Error> {
    if !valid(&value) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, LOCK)?;
    let mut stored = read_stored(directory)?.ok_or(Error::NotFound)?;
    persist_update_locked(directory, &mut stored, value)
}

pub(crate) fn save_locked(
    directory: &Path,
    mut stored: StoredPreferences,
    value: Preferences,
) -> Result<BridgeAppPreferencesUpdate, Error> {
    let update = persist_update_locked(directory, &mut stored, value)?;
    finish_navigation_cleanup(directory, &mut stored);
    Ok(update)
}

fn persist_update_locked(
    directory: &Path,
    stored: &mut StoredPreferences,
    value: Preferences,
) -> Result<BridgeAppPreferencesUpdate, Error> {
    let clear_legacy_navigation = stored.value.restore_navigation != value.restore_navigation;
    if clear_legacy_navigation {
        stored.navigation = Some(Navigation::cleared(value.restore_navigation)?);
        stored.navigation_cleanup_pending = true;
    }
    let clear_clipboard = stored.value.clipboard_seconds != value.clipboard_seconds;
    stored
        .effects
        .schedule(clear_clipboard, clear_legacy_navigation)?;
    stored.value = value;
    persist(directory, INDEX, stored, None)?;
    Ok(BridgeAppPreferencesUpdate {
        value: stored.value.clone(),
        clear_clipboard,
        clear_legacy_navigation,
    })
}

pub(crate) fn decode(raw: &str) -> Result<Preferences, Error> {
    if raw.len() > 4096 {
        return Err(Error::ResourceLimit);
    }
    let value: Preferences = serde_json::from_str(raw).map_err(|_| Error::InvalidArgument)?;
    if !valid(&value) {
        return Err(Error::InvalidArgument);
    }
    Ok(value)
}

pub(crate) fn decode_snapshot(raw: &str) -> Result<Preferences, Error> {
    let value = decode(raw)?;
    let supplied: serde_json::Value =
        serde_json::from_str(raw).map_err(|_| Error::InvalidArgument)?;
    let complete = serde_json::to_value(&value).map_err(|_| Error::Internal)?;
    if supplied != complete {
        return Err(Error::InvalidArgument);
    }
    Ok(value)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preference_snapshots_reject_partial_legacy_and_unknown_fields() {
        let defaults = Preferences::default();
        assert!(decode("{}").unwrap() == defaults);
        assert!(decode_snapshot("{}").is_err());
        let mut snapshot = serde_json::to_value(&defaults).unwrap();
        assert!(decode_snapshot(&snapshot.to_string()).unwrap() == defaults);
        snapshot["idleMinutes"] = serde_json::json!(5.0);
        assert!(decode_snapshot(&snapshot.to_string()).is_err());
        snapshot["idleMinutes"] = serde_json::json!(5);
        snapshot["extra"] = serde_json::json!(true);
        assert!(decode_snapshot(&snapshot.to_string()).is_err());
    }

    #[test]
    fn a_missing_observation_cannot_block_the_preferences_workflow() {
        use futures::executor::block_on;
        assert!(block_on(wait_for_reply(std::future::pending::<()>(), Duration::ZERO,)).is_none());
        assert_eq!(
            block_on(wait_for_observation(std::future::ready("synthetic"))),
            Some("synthetic"),
        );
    }

    #[test]
    fn failed_preference_publication_does_not_remove_navigation_files() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path();
        let previous = Preferences {
            restore_navigation: true,
            ..Preferences::default()
        };
        persist(path, INDEX, &previous, None).unwrap();
        let legacy = path.join("00000000-0000-0000-0000-000000000001.navigation.json");
        std::fs::write(&legacy, b"synthetic location").unwrap();
        let _lock = lock(path, LOCK).unwrap();
        let stored = read_stored(path).unwrap().unwrap();

        // Simulate the destination becoming unavailable after the committed state was read.
        std::fs::rename(path.join(INDEX), path.join("previous-preferences.json")).unwrap();
        std::fs::create_dir(path.join(INDEX)).unwrap();
        assert!(save_locked(path, stored, Preferences::default()).is_err());
        assert_eq!(std::fs::read(legacy).unwrap(), b"synthetic location");
        let original = read::<Preferences>(path, "previous-preferences.json", false)
            .unwrap()
            .unwrap();
        assert!(original.restore_navigation);
    }

    #[test]
    fn preference_and_empty_navigation_commit_together_when_old_file_cleanup_fails() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path();
        let previous = Preferences {
            restore_navigation: true,
            ..Preferences::default()
        };
        persist(path, INDEX, &previous, None).unwrap();
        let obsolete = path.join("workspace-navigation-v1.json");
        std::fs::create_dir(&obsolete).unwrap();

        let update = save(path, Preferences::default()).unwrap();
        assert!(update.clear_legacy_navigation);
        let stored = read_stored(path).unwrap().unwrap();
        assert!(!stored.value.restore_navigation);
        assert!(stored.navigation_cleanup_pending);
        let state = serde_json::to_value(stored.navigation.unwrap()).unwrap();
        assert_eq!(state["records"], serde_json::json!([]));
        assert_eq!(state["enabled"], false);

        let mut presentation = Presentation::default();
        let mut effects = PlatformEffects::new();
        let mut flush = || {
            futures::executor::block_on(presentation.flush(
                path,
                &mut effects,
                |_, _| panic!("no platform capabilities are registered"),
                false,
                false,
                false,
            ))
            .unwrap()
        };
        assert!(!flush().value.restore_navigation);
        assert!(
            read_stored(path)
                .unwrap()
                .unwrap()
                .navigation_cleanup_pending
        );

        std::fs::remove_dir(obsolete).unwrap();
        assert!(!load(path, None).unwrap().unwrap().restore_navigation);
        let snapshot = flush();
        assert!(!snapshot.value.restore_navigation);
        assert!(
            !read_stored(path)
                .unwrap()
                .unwrap()
                .navigation_cleanup_pending
        );
    }

    #[test]
    fn unavailable_legacy_reply_does_not_hide_an_initialized_preference_store() {
        use futures::executor::block_on;
        use std::future::ready;

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        assert!(matches!(
            block_on(ensure_loaded(path, || ready(None))),
            Err(Error::StorageUnavailable)
        ));
        block_on(ensure_loaded(path, || {
            load(path, Some(r#"{"idleMinutes":15}"#)).unwrap();
            ready(None)
        }))
        .unwrap();
        block_on(ensure_loaded(
            path,
            || -> std::future::Ready<Option<String>> {
                panic!("the durable store must bypass the legacy provider")
            },
        ))
        .unwrap();
        assert_eq!(load(path, None).unwrap().unwrap().idle_minutes, 15);
    }

    #[test]
    fn late_acknowledgement_does_not_remove_a_newer_effect() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        let value = load(path, Some("{}")).unwrap().unwrap();
        let value = save(
            path,
            Preferences {
                clipboard_seconds: 15,
                ..value
            },
        )
        .unwrap()
        .value;
        let first = read_stored(path)
            .unwrap()
            .unwrap()
            .effects
            .clear_clipboard
            .unwrap();
        save(
            path,
            Preferences {
                clipboard_seconds: 60,
                ..value
            },
        )
        .unwrap();
        acknowledge(path, BridgePreferenceEffect::ClearClipboard, first).unwrap();
        let pending = read_stored(path).unwrap().unwrap().effects.clear_clipboard;
        assert!(pending.is_some_and(|sequence| sequence > first));
    }

    #[test]
    fn failed_platform_effect_is_retried_without_replaying_completed_effects() {
        use BridgePreferenceEffect::*;
        use futures::executor::block_on;
        use std::cell::RefCell;

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        load(
            path,
            Some(r#"{"restoreNavigation":true,"clipboardSeconds":15}"#),
        )
        .unwrap();
        save(path, Preferences::default()).unwrap();

        let observed = RefCell::new(Vec::new());
        let first = |effect, _| -> BoxFuture<'static, bool> {
            observed.borrow_mut().push(effect);
            Box::pin(std::future::ready(!matches!(effect, ClearClipboard)))
        };
        let published = block_on(Presentation::default().flush(
            path,
            &mut PlatformEffects::new(),
            first,
            true,
            true,
            true,
        ))
        .unwrap();
        assert!(matches!(
            BridgePreferenceSnapshot {
                value: published.value.clone(),
                confirmed: published.confirmed,
            }
            .for_read(BridgePreferenceReadPurpose::Clipboard),
            Err(Error::StorageUnavailable)
        ));
        let published = published
            .for_read(BridgePreferenceReadPurpose::Startup)
            .unwrap();
        assert!(!published.confirmed);
        assert!(published.value == Preferences::default());
        assert!(observed.borrow().as_slice() == [ClearClipboard, ClearLegacyNavigation, Publish]);
        observed.borrow_mut().clear();
        let next = |effect, _| -> BoxFuture<'static, bool> {
            observed.borrow_mut().push(effect);
            Box::pin(std::future::ready(true))
        };
        let published = block_on(Presentation::default().flush(
            path,
            &mut PlatformEffects::new(),
            next,
            true,
            true,
            true,
        ))
        .unwrap();
        assert!(published.confirmed);
        assert!(observed.borrow().as_slice() == [ClearClipboard, Publish]);
        assert!(
            read_stored(path)
                .unwrap()
                .unwrap()
                .effects
                .pending()
                .next()
                .is_none()
        );
    }

    #[test]
    fn save_requires_confirmation_after_retrying_a_pending_effect() {
        use BridgePreferenceEffect::*;
        use futures::executor::block_on;
        use std::cell::Cell;

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        load(
            path,
            Some(r#"{"clipboardSeconds":15,"restoreNavigation":true}"#),
        )
        .unwrap();
        let legacy = path.join("00000000-0000-0000-0000-000000000001.navigation.json");
        std::fs::write(&legacy, b"synthetic location").unwrap();
        assert!(read_save_policy(path).unwrap().automatic_enabled);
        assert_eq!(idle_remaining_ms(path, 60_000), 240_000);
        let expected = Preferences {
            backup_enabled: false,
            backup_limit: 3,
            idle_minutes: 1,
            ..Preferences::default()
        };
        let calls = Cell::new(0);
        let notices = Cell::new(0);
        let committed = || -> BoxFuture<'static, ()> {
            assert_eq!(idle_remaining_ms(path, 60_000), 0);
            assert!(legacy.exists());
            notices.set(notices.get() + 1);
            Box::pin(std::future::ready(()))
        };
        let apply = |effect, _| -> BoxFuture<'static, bool> {
            assert_eq!(notices.get(), 1);
            assert!(!legacy.exists());
            if matches!(effect, ClearClipboard) {
                calls.set(calls.get() + 1);
            }
            Box::pin(std::future::ready(!matches!(effect, ClearClipboard)))
        };
        let result = block_on(Presentation::default().write(
            path,
            &mut PlatformEffects::new(),
            expected.clone(),
            None,
            committed,
            apply,
            true,
            true,
            false,
        ));
        assert!(matches!(result, Err(Error::StorageUnavailable)));
        assert_eq!(calls.get(), 2);
        assert_eq!(notices.get(), 1);
        let stored = read_stored(path).unwrap().unwrap();
        assert!(stored.value == expected);
        assert_eq!(stored.effects.clear_clipboard, Some(1));
        let policy = read_save_policy(path).unwrap();
        assert!(!policy.automatic_enabled);
        assert_eq!(policy.retention_limit, 3);
        let _writer = lock(path, LOCK).unwrap();
        assert_eq!(idle_remaining_ms(path, 60_000), 0);
        assert_eq!(idle_remaining_ms(&path.join("unavailable"), 0), 0);
    }

    #[test]
    fn timeout_retains_the_original_effect_across_settings_presentations() {
        use futures::executor::block_on;
        use std::cell::Cell;

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        load(path, Some(r#"{"clipboardSeconds":15}"#)).unwrap();
        save(path, Preferences::default()).unwrap();
        let (settle, reply) = oneshot::channel::<bool>();
        let mut reply = Some(reply);
        let mut effects = PlatformEffects {
            wait: Duration::ZERO,
            ..PlatformEffects::new()
        };
        let first = block_on(Presentation::default().flush(
            path,
            &mut effects,
            |effect, _| -> BoxFuture<'static, bool> {
                assert!(matches!(effect, BridgePreferenceEffect::ClearClipboard));
                let reply = reply.take().unwrap();
                Box::pin(async move { reply.await.unwrap_or(false) })
            },
            true,
            false,
            false,
        ))
        .unwrap();
        assert!(!first.confirmed);

        let updated = Preferences {
            clipboard_seconds: 60,
            ..first.value
        };
        let mut replacement = Presentation::default();
        let written = block_on(replacement.write(
            path,
            &mut effects,
            updated.clone(),
            None,
            || Box::pin(std::future::ready(())),
            |_, _| panic!("a replacement must wait for the original effect"),
            true,
            false,
            false,
        ));
        assert!(matches!(written, Err(Error::StorageUnavailable)));
        assert!(read_stored(path).unwrap().unwrap().value == updated);
        settle.send(true).unwrap();

        let calls = Cell::new(0);
        let confirmed = block_on(replacement.flush(
            path,
            &mut effects,
            |effect, value| -> BoxFuture<'static, bool> {
                assert!(matches!(effect, BridgePreferenceEffect::ClearClipboard));
                assert_eq!(value.clipboard_seconds, 60);
                calls.set(calls.get() + 1);
                Box::pin(std::future::ready(true))
            },
            true,
            false,
            false,
        ))
        .unwrap();
        assert!(confirmed.confirmed);
        assert_eq!(calls.get(), 1);
    }

    #[test]
    fn a_late_reply_resumes_the_latest_presentation_without_another_request() {
        use futures::executor::block_on;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let root = tempfile::tempdir().unwrap();
        let path = root.path();
        load(path, Some(r#"{"clipboardSeconds":15}"#)).unwrap();
        save(path, Preferences::default()).unwrap();
        let (settle, reply) = oneshot::channel();
        let commands = AsyncMutex::new(PlatformEffects {
            wait: Duration::ZERO,
            ..PlatformEffects::new()
        });
        let calls = Arc::new(AtomicUsize::new(0));
        block_on(async {
            let mut effects = commands.lock().await;
            effects.start(
                path,
                PlatformEffect::Cleanup(BridgePreferenceEffect::ClearClipboard, 1),
                Box::pin(async move { reply.await.unwrap_or(false) }),
            );
            let watch = effects
                .watch(
                    path,
                    Resume {
                        presentation: Presentation::default(),
                        apply: Arc::new(|_, _| panic!("old presentation must be superseded")),
                        manages_clipboard: true,
                        presents_preferences: false,
                        has_legacy_navigation: false,
                    },
                )
                .unwrap();

            let latest = Preferences {
                clipboard_seconds: 60,
                ..Preferences::default()
            };
            save(path, latest).unwrap();
            let counted = calls.clone();
            assert!(
                effects
                    .watch(
                        path,
                        Resume {
                            presentation: Presentation::default(),
                            apply: Arc::new(move |effect, value| {
                                assert!(matches!(effect, BridgePreferenceEffect::ClearClipboard));
                                assert_eq!(value.clipboard_seconds, 60);
                                counted.fetch_add(1, Ordering::Relaxed);
                                Box::pin(std::future::ready(true))
                            }),
                            manages_clipboard: true,
                            presents_preferences: false,
                            has_legacy_navigation: false,
                        }
                    )
                    .is_none()
            );
            drop(effects);
            settle.send(true).unwrap();
            resume_pending(&commands, path.to_owned(), watch).await;
        });
        assert_eq!(calls.load(Ordering::Relaxed), 1);
        assert!(
            read_stored(path)
                .unwrap()
                .unwrap()
                .effects
                .clear_clipboard
                .is_none()
        );
    }

    #[test]
    fn imports_once_and_only_clears_clipboard_when_its_lifetime_changes() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        assert!(load(directory, None).unwrap().is_none());
        let imported = load(
            directory,
            Some(r#"{"appearance":"dark","clipboardSeconds":15}"#),
        )
        .unwrap()
        .unwrap();
        assert_eq!(imported.appearance, "dark");
        assert_eq!(imported.backup_limit, 12);
        let update = save(
            directory,
            Preferences {
                list_density: "compact".into(),
                ..imported
            },
        )
        .unwrap();
        assert!(!update.clear_clipboard);
        let update = save(
            directory,
            Preferences {
                clipboard_seconds: 60,
                ..update.value
            },
        )
        .unwrap();
        assert!(update.clear_clipboard);
        let reopened = load(directory, Some(r#"{"clipboardSeconds":15}"#))
            .unwrap()
            .unwrap();
        assert_eq!(reopened.clipboard_seconds, 60);
        assert_eq!(reopened.list_density, "compact");
        assert!(matches!(
            save(
                directory,
                Preferences {
                    idle_minutes: 3,
                    ..reopened
                }
            ),
            Err(Error::InvalidArgument)
        ));
    }
}
