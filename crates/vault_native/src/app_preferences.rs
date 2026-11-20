use crate::{
    api::{
        BridgeAppPreferences as Preferences, BridgeAppPreferencesUpdate, BridgeReadError as Error,
    },
    interaction_policy::{CLIPBOARD_LIFETIMES, DEFAULT_CLIPBOARD_LIFETIME},
    recent_vaults::lock,
    workspace_metadata::{Navigation, clear_obsolete_navigation, persist, read},
};
use futures::future::BoxFuture;
use serde::{Deserialize, Serialize};
use std::path::Path;

pub(crate) const INDEX: &str = "app-preferences-v1.json";
pub(crate) const LOCK: &str = "app-preferences.lock";
pub(crate) const IDLE_MINUTES: [u32; 6] = [1, 2, 5, 10, 15, 30];
pub(crate) const BACKUP_LIMITS: [u32; 4] = [1, 3, 6, 12];

#[derive(Deserialize, Serialize)]
pub(crate) struct StoredPreferences {
    #[serde(flatten)]
    pub(crate) value: Preferences,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub(crate) navigation: Option<Navigation>,
    #[serde(default)]
    navigation_cleanup_pending: bool,
}

/// The caller holds the preferences file lock.
pub(crate) fn read_stored(directory: &Path) -> Result<Option<StoredPreferences>, Error> {
    let stored = read::<StoredPreferences>(directory, INDEX, false)?;
    if stored.as_ref().is_some_and(|stored| !valid(&stored.value)) {
        return Err(Error::InvalidDatabase);
    }
    Ok(stored)
}

fn finish_navigation_cleanup(directory: &Path, stored: &mut StoredPreferences) {
    if stored.navigation_cleanup_pending && clear_obsolete_navigation(directory).is_ok() {
        stored.navigation_cleanup_pending = false;
        // A failed acknowledgement leaves the persisted cleanup available to retry.
        let _ = persist(directory, INDEX, stored, None);
    }
}

#[derive(Default)]
pub(crate) struct Presentation {
    presented: bool,
    clear_clipboard: bool,
    clear_legacy_navigation: bool,
}

impl Presentation {
    pub(crate) fn schedule(&mut self, update: &BridgeAppPreferencesUpdate) {
        self.presented = false;
        self.clear_clipboard |= update.clear_clipboard;
        self.clear_legacy_navigation |= update.clear_legacy_navigation;
    }

    pub(crate) fn next(&self) -> Option<crate::api::BridgePreferenceEffect> {
        use crate::api::BridgePreferenceEffect::*;
        if self.clear_clipboard {
            Some(ClearClipboard)
        } else if self.clear_legacy_navigation {
            Some(ClearLegacyNavigation)
        } else if !self.presented {
            Some(Publish)
        } else {
            None
        }
    }

    pub(crate) fn acknowledge(&mut self, effect: crate::api::BridgePreferenceEffect) {
        use crate::api::BridgePreferenceEffect::*;
        if self.next() != Some(effect) {
            return;
        }
        match effect {
            ClearClipboard => self.clear_clipboard = false,
            ClearLegacyNavigation => self.clear_legacy_navigation = false,
            Publish => self.presented = true,
        }
    }

    pub(crate) async fn flush(
        &mut self,
        value: &Preferences,
        apply: impl Fn(
            crate::api::BridgePreferenceEffect,
            Preferences,
        ) -> BoxFuture<'static, bool>,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<(), Error> {
        use crate::api::BridgePreferenceEffect::*;
        while let Some(effect) = self.next() {
            let requested = match effect {
                ClearClipboard if manages_clipboard => Some(ClearClipboard),
                Publish if presents_preferences => Some(Publish),
                ClearLegacyNavigation if has_legacy_navigation => Some(ClearLegacyNavigation),
                _ => None,
            };
            if let Some(requested) = requested
                && !apply(requested, value.clone()).await
            {
                return Err(Error::StorageUnavailable);
            }
            self.acknowledge(effect);
        }
        Ok(())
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
    if let Some(mut stored) = read_stored(directory)? {
        finish_navigation_cleanup(directory, &mut stored);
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

pub(crate) fn save(
    directory: &Path,
    value: Preferences,
) -> Result<BridgeAppPreferencesUpdate, Error> {
    if !valid(&value) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, LOCK)?;
    let stored = read_stored(directory)?.ok_or(Error::NotFound)?;
    save_locked(directory, stored, value)
}

pub(crate) fn save_locked(
    directory: &Path,
    mut stored: StoredPreferences,
    value: Preferences,
) -> Result<BridgeAppPreferencesUpdate, Error> {
    let clear_legacy_navigation = stored.value.restore_navigation != value.restore_navigation;
    if clear_legacy_navigation {
        stored.navigation = Some(Navigation::cleared(value.restore_navigation));
        stored.navigation_cleanup_pending = true;
    }
    let clear_clipboard = stored.value.clipboard_seconds != value.clipboard_seconds;
    stored.value = value;
    persist(directory, INDEX, &stored, None)?;
    finish_navigation_cleanup(directory, &mut stored);
    Ok(BridgeAppPreferencesUpdate {
        value: stored.value,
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

#[cfg(test)]
mod tests {
    use super::*;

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

        std::fs::remove_dir(obsolete).unwrap();
        assert!(!load(path, None).unwrap().unwrap().restore_navigation);
        assert!(!read_stored(path).unwrap().unwrap().navigation_cleanup_pending);
    }

    #[test]
    fn pending_effects_are_retried_until_acknowledged() {
        use crate::api::BridgePreferenceEffect::*;
        let mut presentation = Presentation::default();
        assert!(matches!(presentation.next(), Some(Publish)));
        presentation.schedule(&BridgeAppPreferencesUpdate {
            value: Preferences::default(),
            clear_clipboard: true,
            clear_legacy_navigation: true,
        });
        presentation.acknowledge(Publish);
        assert!(matches!(presentation.next(), Some(ClearClipboard)));
        presentation.acknowledge(ClearClipboard);
        assert!(matches!(
            presentation.next(),
            Some(ClearLegacyNavigation)
        ));
        presentation.acknowledge(ClearLegacyNavigation);
        assert!(matches!(presentation.next(), Some(Publish)));
        presentation.acknowledge(Publish);
        assert!(presentation.next().is_none());
    }

    #[test]
    fn failed_platform_effect_is_retried_without_replaying_completed_effects() {
        use crate::api::BridgePreferenceEffect::*;
        use futures::executor::block_on;
        use std::sync::atomic::{AtomicUsize, Ordering};
        let mut presentation = Presentation::default();
        let value = Preferences::default();
        presentation.schedule(&BridgeAppPreferencesUpdate {
            value: value.clone(),
            clear_clipboard: true,
            clear_legacy_navigation: true,
        });
        let observed = AtomicUsize::new(0);
        let first = |effect, _| -> BoxFuture<'static, bool> {
            observed.fetch_add(1, Ordering::SeqCst);
            Box::pin(std::future::ready(!matches!(effect, Publish)))
        };
        assert_eq!(
            block_on(presentation.flush(&value, first, true, true, true)),
            Err(Error::StorageUnavailable)
        );
        assert_eq!(observed.load(Ordering::SeqCst), 3);
        let next = |effect, _| -> BoxFuture<'static, bool> {
            assert!(matches!(effect, Publish));
            Box::pin(std::future::ready(true))
        };
        assert!(block_on(presentation.flush(&value, next, true, true, true)).is_ok());
        assert!(presentation.next().is_none());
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
