//! Application layout preferences, shared by every UI and platform.
use crate::{
    api::{BridgePaneWidthState as State, BridgePaneWidths as Widths, BridgeReadError as Error},
    recent_vaults::lock,
    workspace_metadata::{persist, read},
};
use flutter_rust_bridge::{DartFnFuture, for_generated::futures::lock::Mutex as AsyncMutex};
use std::path::Path;

const INDEX: &str = "workspace-pane-widths-v1.json";
const LOCK: &str = "workspace-pane-widths.lock";

fn valid(value: &Widths) -> bool {
    value.sidebar.is_finite()
        && value.entries.is_finite()
        && value.sidebar > 0.0
        && value.entries > 0.0
}

static COMMANDS: AsyncMutex<()> = AsyncMutex::new(());

pub(crate) async fn read_widths(
    directory: &Path,
    legacy: impl Fn() -> DartFnFuture<Option<String>>,
) -> Result<State, Error> {
    let _command = COMMANDS.lock().await;
    if let Some(state) = load(directory, None)? {
        return Ok(state);
    }
    let payload = legacy().await.ok_or(Error::StorageUnavailable)?;
    load(directory, Some(&payload))?.ok_or(Error::Internal)
}

pub(crate) async fn write_widths(directory: &Path, widths: Widths) -> Result<(), Error> {
    let _command = COMMANDS.lock().await;
    save(directory, widths)
}

fn load(directory: &Path, legacy: Option<&str>) -> Result<Option<State>, Error> {
    let _lock = lock(directory, LOCK)?;
    if let Some(state) = read::<State>(directory, INDEX, false)? {
        if state.widths.as_ref().is_some_and(|value| !valid(value)) {
            return Err(Error::InvalidDatabase);
        }
        return Ok(Some(state));
    }
    let Some(legacy) = legacy else {
        return Ok(None);
    };
    if legacy.len() > 4096 {
        return Err(Error::ResourceLimit);
    }
    let snapshot: serde_json::Value =
        serde_json::from_str(legacy).map_err(|_| Error::InvalidDatabase)?;
    let widths = if snapshot.is_null() || snapshot.as_object().is_some_and(|map| map.is_empty()) {
        None
    } else {
        let widths: Widths =
            serde_json::from_value(snapshot).map_err(|_| Error::InvalidDatabase)?;
        if !valid(&widths) {
            return Err(Error::InvalidDatabase);
        }
        Some(widths)
    };
    let state = State { widths };
    persist(directory, INDEX, &state, None)?;
    Ok(Some(state))
}

fn save(directory: &Path, widths: Widths) -> Result<(), Error> {
    if !valid(&widths) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, LOCK)?;
    persist(
        directory,
        INDEX,
        &State {
            widths: Some(widths),
        },
        None,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn migration_is_once_including_absent_preferences_and_updates_survive_reopen() {
        let root = tempfile::tempdir().unwrap();
        let dir = root.path();
        assert!(load(dir, None).unwrap().is_none());
        assert!(load(dir, Some("{}")).unwrap().unwrap().widths.is_none());
        assert!(
            load(dir, Some(r#"{"sidebar":200,"entries":400}"#))
                .unwrap()
                .unwrap()
                .widths
                .is_none()
        );
        save(
            dir,
            Widths {
                sidebar: 240.0,
                entries: 380.0,
            },
        )
        .unwrap();
        let saved = load(dir, Some("invalid legacy ignored"))
            .unwrap()
            .unwrap()
            .widths
            .unwrap();
        assert_eq!(saved.sidebar, 240.0);
        assert_eq!(saved.entries, 380.0);
        assert!(
            save(
                dir,
                Widths {
                    sidebar: f64::NAN,
                    entries: 380.0
                }
            )
            .is_err()
        );
        assert!(
            save(
                dir,
                Widths {
                    sidebar: 0.0,
                    entries: 380.0
                }
            )
            .is_err()
        );
    }
}
