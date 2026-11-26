//! Application layout preferences, shared by every UI and platform.
use crate::{
    api::{BridgePaneWidthState as State, BridgePaneWidths as Widths, BridgeReadError as Error},
    app_preferences::wait_for_observation,
    recent_vaults::lock,
    workspace_metadata::{persist, read},
};
use futures::future::BoxFuture;
use std::{path::Path, sync::Mutex};

const INDEX: &str = "workspace-pane-widths-v1.json";
const LOCK: &str = "workspace-pane-widths.lock";

fn valid(value: &Widths) -> bool {
    value.sidebar.is_finite()
        && value.entries.is_finite()
        && value.sidebar > 0.0
        && value.entries > 0.0
}

pub(crate) async fn read_widths(
    directory: &Path,
    legacy: impl Fn() -> BoxFuture<'static, Option<String>>,
) -> Result<State, Error> {
    if let Some(state) = load(directory, None)? {
        return Ok(state);
    }
    // The host observation must not delay a new width commit. Recheck the
    // stored record under the same file lock used by a writer before importing.
    let payload = wait_for_observation(legacy()).await.flatten();
    load(directory, payload.as_deref())?.ok_or(Error::StorageUnavailable)
}

#[derive(Default)]
pub(crate) struct WriteOrder(Mutex<u64>);

impl WriteOrder {
    pub(crate) fn begin(&self) -> Result<u64, Error> {
        let mut latest = self.0.lock().map_err(|_| Error::Internal)?;
        *latest = latest.checked_add(1).ok_or(Error::ResourceLimit)?;
        Ok(*latest)
    }

    pub(crate) fn write(&self, directory: &Path, ticket: u64, widths: Widths) -> Result<(), Error> {
        let mut latest = self.0.lock().map_err(|_| Error::Internal)?;
        if ticket == 0 || *latest != ticket {
            return Ok(());
        }
        *latest = latest.checked_add(1).ok_or(Error::ResourceLimit)?;
        save(directory, widths)
    }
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
    fn a_delayed_write_cannot_replace_the_latest_resize() {
        let root = tempfile::tempdir().unwrap();
        let order = WriteOrder::default();
        let earlier = order.begin().unwrap();
        let later = order.begin().unwrap();
        order
            .write(
                root.path(),
                later,
                Widths {
                    sidebar: 240.0,
                    entries: 380.0,
                },
            )
            .unwrap();
        order
            .write(
                root.path(),
                earlier,
                Widths {
                    sidebar: 190.0,
                    entries: 300.0,
                },
            )
            .unwrap();
        order
            .write(
                root.path(),
                later,
                Widths {
                    sidebar: 200.0,
                    entries: 320.0,
                },
            )
            .unwrap();
        let saved = load(root.path(), None).unwrap().unwrap().widths.unwrap();
        assert_eq!((saved.sidebar, saved.entries), (240.0, 380.0));
    }

    #[test]
    fn a_delayed_migration_cannot_block_or_replace_a_new_width_commit() {
        use futures::{channel::oneshot, executor::block_on, join};
        use std::cell::RefCell;

        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let (started, entered) = oneshot::channel();
        let (reply, observed) = oneshot::channel::<String>();
        let observation = RefCell::new(Some((started, observed)));
        let migrate = read_widths(directory, || {
            let (started, observed) = observation.borrow_mut().take().unwrap();
            started.send(()).unwrap();
            Box::pin(async move { observed.await.ok() })
        });
        let update = async {
            entered.await.unwrap();
            save(
                directory,
                Widths {
                    sidebar: 240.0,
                    entries: 380.0,
                },
            )
            .unwrap();
            reply
                .send(r#"{"sidebar":190,"entries":300}"#.into())
                .unwrap();
        };
        let (result, ()) = block_on(async { join!(migrate, update) });
        let widths = result.unwrap().widths.unwrap();
        assert_eq!(widths.sidebar, 240.0);
        assert_eq!(widths.entries, 380.0);
    }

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
