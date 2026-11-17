use crate::{
    api::{
        BridgeAppPreferences as Preferences, BridgeAppPreferencesUpdate, BridgeReadError as Error,
    },
    interaction_policy::{CLIPBOARD_LIFETIMES, DEFAULT_CLIPBOARD_LIFETIME},
    recent_vaults::lock,
    workspace_metadata::{persist, read, set_navigation_enabled},
};
use std::path::Path;

const INDEX: &str = "app-preferences-v1.json";
const LOCK: &str = "app-preferences.lock";
pub(crate) const IDLE_MINUTES: [u32; 6] = [1, 2, 5, 10, 15, 30];
pub(crate) const BACKUP_LIMITS: [u32; 4] = [1, 3, 6, 12];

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
        } else if self.presented {
            None
        } else if self.clear_legacy_navigation {
            Some(PublishAndClearLegacyNavigation)
        } else {
            Some(Publish)
        }
    }

    pub(crate) fn acknowledge(&mut self, effect: crate::api::BridgePreferenceEffect) {
        use crate::api::BridgePreferenceEffect::*;
        if self.next() != Some(effect) {
            return;
        }
        match effect {
            ClearClipboard => self.clear_clipboard = false,
            Publish | PublishAndClearLegacyNavigation => {
                self.clear_legacy_navigation = false;
                self.presented = true;
            }
        }
    }

    pub(crate) async fn flush(
        &mut self,
        value: &Preferences,
        apply: impl Fn(
            crate::api::BridgePreferenceEffect,
            Preferences,
        ) -> flutter_rust_bridge::DartFnFuture<bool>,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<(), Error> {
        use crate::api::BridgePreferenceEffect::*;
        while let Some(effect) = self.next() {
            let requested = match effect {
                ClearClipboard if manages_clipboard => Some(ClearClipboard),
                Publish if presents_preferences => Some(Publish),
                PublishAndClearLegacyNavigation if has_legacy_navigation => Some(effect),
                PublishAndClearLegacyNavigation if presents_preferences => Some(Publish),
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
    if let Some(value) = read::<Preferences>(directory, INDEX, false)? {
        return valid(&value)
            .then_some(Some(value))
            .ok_or(Error::InvalidDatabase);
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
    let previous: Preferences = read(directory, INDEX, false)?.ok_or(Error::NotFound)?;
    if !valid(&previous) {
        return Err(Error::InvalidDatabase);
    }
    let clear_legacy_navigation = if previous.restore_navigation != value.restore_navigation {
        set_navigation_enabled(
            directory,
            previous.restore_navigation,
            value.restore_navigation,
        )?
    } else {
        false
    };
    let clear_clipboard = previous.clipboard_seconds != value.clipboard_seconds;
    persist(directory, INDEX, &value, None)?;
    Ok(BridgeAppPreferencesUpdate {
        value,
        clear_clipboard,
        clear_legacy_navigation,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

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
            Some(PublishAndClearLegacyNavigation)
        ));
        presentation.acknowledge(PublishAndClearLegacyNavigation);
        assert!(presentation.next().is_none());
    }

    #[test]
    fn failed_platform_effect_is_retried_without_replaying_completed_effects() {
        use crate::api::BridgePreferenceEffect::*;
        use flutter_rust_bridge::for_generated::futures::executor::block_on;
        use std::sync::atomic::{AtomicUsize, Ordering};
        let mut presentation = Presentation::default();
        let value = Preferences::default();
        presentation.schedule(&BridgeAppPreferencesUpdate {
            value: value.clone(),
            clear_clipboard: true,
            clear_legacy_navigation: true,
        });
        let observed = AtomicUsize::new(0);
        let first = |effect, _| -> flutter_rust_bridge::DartFnFuture<bool> {
            observed.fetch_add(1, Ordering::SeqCst);
            Box::pin(std::future::ready(matches!(effect, ClearClipboard)))
        };
        assert_eq!(
            block_on(presentation.flush(&value, first, true, true, true)),
            Err(Error::StorageUnavailable)
        );
        assert_eq!(observed.load(Ordering::SeqCst), 2);
        let next = |effect, _| -> flutter_rust_bridge::DartFnFuture<bool> {
            assert!(matches!(effect, PublishAndClearLegacyNavigation));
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
