//! Shared settings operation identity, revocation and lost-reply confirmation.
use crate::api::{
    BridgeBackupLocation as Location, BridgeBackupLocationReply as Reply,
    BridgeBackupLocationResult as Outcome, BridgeBackupLocationWarning as Warning,
};
use crate::backup_location::SelectionState;
use std::future::Future;
use std::sync::{Mutex, Weak};

use crate::api::{BridgeAppPreferences, BridgePreferenceWriteIdentity, BridgeReadError};

struct PreferenceOperation {
    operation: String,
    expected: BridgeAppPreferences,
    active: bool,
    attempted: bool,
    confirmed: bool,
}
struct PreferenceWindow {
    presentation: String,
    pending: Option<PreferenceOperation>,
    backup_location: Option<BackupLocationOperation>,
}

struct BackupLocationOperation {
    id: String,
    selection: Weak<SelectionState>,
    ticket: Option<u64>,
    committed_generation: Option<u64>,
}
// The application's dedicated settings window owns at most one autosave.
static PREFERENCE_WINDOW: Mutex<Option<PreferenceWindow>> = Mutex::new(None);

pub(crate) fn preference_window(presentation: &str, visible: bool) -> Result<(), BridgeReadError> {
    if presentation.is_empty() || presentation.len() > 128 {
        return Err(BridgeReadError::InvalidArgument);
    }
    let retired = {
        let mut window = PREFERENCE_WINDOW
            .lock()
            .map_err(|_| BridgeReadError::Internal)?;
        let matches = window
            .as_ref()
            .is_some_and(|window| window.presentation == presentation);
        if visible == matches {
            return Ok(());
        }
        if let Some(write) = window
            .as_ref()
            .and_then(|window| window.backup_location.as_ref())
            && let Some(ticket) = write.ticket
            && let Some(selection) = write.selection.upgrade()
        {
            // Keep admission serialized until the exact reservation is retired.
            match selection.transition(3, ticket, 0) {
                Ok(_) | Err(crate::Status::StaleEpoch) => {}
                Err(_) => return Err(BridgeReadError::Internal),
            }
        }
        if visible {
            window.replace(PreferenceWindow {
                presentation: presentation.into(),
                pending: None,
                backup_location: None,
            })
        } else {
            window.take()
        }
    };
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    if let Some(window) = retired {
        crate::typed_quick::cancel_window_prompt(&window.presentation);
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    drop(retired);
    Ok(())
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn with_live_window<T>(
    presentation: Option<&str>,
    action: impl FnOnce() -> Result<T, crate::api::BridgeQuickUnlockError>,
) -> Result<T, crate::api::BridgeQuickUnlockError> {
    use crate::api::BridgeQuickUnlockError as Error;
    let Some(presentation) = presentation else {
        return action();
    };
    let window = PREFERENCE_WINDOW.lock().map_err(|_| Error::Internal)?;
    if window
        .as_ref()
        .is_none_or(|window| window.presentation != presentation)
    {
        return Err(Error::Cancelled);
    }
    action()
}

pub(crate) fn begin_backup_location_write(
    presentation: &str,
    operation: &str,
    selection: Weak<SelectionState>,
    reserve: impl FnOnce() -> Result<u64, crate::Status>,
) -> Result<u64, crate::Status> {
    use crate::Status;
    if operation.is_empty() || operation.len() > 128 {
        return Err(Status::InvalidArgument);
    }
    let mut window = PREFERENCE_WINDOW.lock().map_err(|_| Status::Internal)?;
    let current = window
        .as_mut()
        .filter(|window| window.presentation == presentation)
        .ok_or(Status::StaleEpoch)?;
    if current.pending.as_ref().is_some_and(|write| write.active)
        || current
            .backup_location
            .as_ref()
            .is_some_and(|write| write.id == operation || write.ticket.is_some())
    {
        return Err(Status::Conflict);
    }
    let mut write = BackupLocationOperation {
        id: operation.into(),
        selection,
        ticket: None,
        committed_generation: None,
    };
    let ticket = reserve();
    write.ticket = ticket.as_ref().ok().copied();
    current.backup_location = Some(write);
    ticket
}

pub(crate) fn finish_backup_location_write(
    presentation: &str,
    operation: &str,
    generation: u64,
    selection: usize,
    publish_receipt: bool,
    finish: impl FnOnce() -> Result<(), crate::Status>,
) -> Result<(), crate::Status> {
    use crate::Status;
    let mut window = PREFERENCE_WINDOW.lock().map_err(|_| Status::Internal)?;
    let write = window
        .as_mut()
        .filter(|window| window.presentation == presentation)
        .and_then(|window| window.backup_location.as_mut())
        .filter(|write| write.id == operation && write.selection.as_ptr() as usize == selection)
        .ok_or(Status::StaleEpoch)?;
    if write.committed_generation == Some(generation) {
        return Err(Status::Conflict);
    }
    if write.ticket != Some(generation) {
        return Err(Status::StaleEpoch);
    }
    let result = finish();
    write.ticket = None;
    result?;
    if publish_receipt {
        write.committed_generation = Some(generation);
    }
    Ok(())
}

pub(crate) fn cancel_backup_location_write(
    presentation: &str,
    ticket: u64,
    selection: usize,
    cancel: impl FnOnce() -> Result<(), crate::Status>,
) -> Result<(), crate::Status> {
    use crate::Status;
    let mut window = PREFERENCE_WINDOW.lock().map_err(|_| Status::Internal)?;
    if let Some(window) = window.as_mut()
        && let Some(write) = window.backup_location.as_mut()
        && write.selection.as_ptr() as usize == selection
        && write.ticket == Some(ticket)
    {
        if window.presentation != presentation {
            return Err(Status::StaleEpoch);
        }
        cancel()?;
        write.ticket = None;
    } else {
        cancel()?;
    }
    Ok(())
}

pub(crate) fn backup_location_receipt(
    presentation: &str,
    generation: u64,
) -> Result<Option<String>, BridgeReadError> {
    let window = PREFERENCE_WINDOW
        .lock()
        .map_err(|_| BridgeReadError::Internal)?;
    Ok(window
        .as_ref()
        .filter(|window| window.presentation == presentation)
        .and_then(|window| window.backup_location.as_ref())
        .filter(|write| write.committed_generation == Some(generation))
        .map(|write| write.id.clone()))
}

pub(crate) struct PreferenceWrite<'a>(&'a BridgePreferenceWriteIdentity);

impl Drop for PreferenceWrite<'_> {
    fn drop(&mut self) {
        let _ = preference_operation(self.0, |pending| {
            pending.active = false;
            Ok(())
        });
    }
}

pub(crate) fn begin_preference_write<'a>(
    identity: &'a BridgePreferenceWriteIdentity,
    expected: &BridgeAppPreferences,
) -> Result<PreferenceWrite<'a>, BridgeReadError> {
    if identity.operation.is_empty() || identity.operation.len() > 128 {
        return Err(BridgeReadError::InvalidArgument);
    }
    let mut window = PREFERENCE_WINDOW
        .lock()
        .map_err(|_| BridgeReadError::Internal)?;
    let window = window
        .as_mut()
        .filter(|window| window.presentation == identity.presentation)
        .ok_or(BridgeReadError::StaleEpoch)?;
    if window
        .backup_location
        .as_ref()
        .is_some_and(|write| write.ticket.is_some())
        || window
            .pending
            .as_ref()
            .is_some_and(|pending| pending.active || pending.operation == identity.operation)
    {
        return Err(BridgeReadError::Conflict);
    }
    window.pending = Some(PreferenceOperation {
        operation: identity.operation.clone(),
        expected: expected.clone(),
        active: true,
        attempted: false,
        confirmed: false,
    });
    Ok(PreferenceWrite(identity))
}

fn preference_operation<T>(
    identity: &BridgePreferenceWriteIdentity,
    action: impl FnOnce(&mut PreferenceOperation) -> Result<T, BridgeReadError>,
) -> Result<T, BridgeReadError> {
    let mut window = PREFERENCE_WINDOW
        .lock()
        .map_err(|_| BridgeReadError::Internal)?;
    let pending = window
        .as_mut()
        .filter(|window| window.presentation == identity.presentation)
        .and_then(|window| window.pending.as_mut())
        .filter(|pending| pending.operation == identity.operation)
        .ok_or(BridgeReadError::StaleEpoch)?;
    action(pending)
}

pub(crate) fn commit_preference_write(
    identity: &BridgePreferenceWriteIdentity,
    value: &BridgeAppPreferences,
    commit: impl FnOnce() -> (bool, bool),
) -> Result<(bool, bool), BridgeReadError> {
    preference_operation(identity, |pending| {
        if !pending.active || pending.attempted || pending.expected != *value {
            return Err(BridgeReadError::Conflict);
        }
        pending.attempted = true;
        // Close and replacement share this lock with persistence. The caller
        // has already acquired the store lock, and no UI reply is awaited here.
        Ok(commit())
    })
}

pub(crate) fn confirm_preference_publication(
    identity: &BridgePreferenceWriteIdentity,
) -> Result<(), BridgeReadError> {
    preference_operation(identity, |pending| {
        if !pending.active || !pending.attempted {
            return Err(BridgeReadError::StaleEpoch);
        }
        pending.confirmed = true;
        Ok(())
    })
}

pub(crate) fn preference_receipt(presentation: &str) -> Result<Option<String>, BridgeReadError> {
    let window = PREFERENCE_WINDOW
        .lock()
        .map_err(|_| BridgeReadError::Internal)?;
    Ok(window
        .as_ref()
        .filter(|window| window.presentation == presentation)
        .and_then(|window| window.pending.as_ref())
        .filter(|pending| pending.confirmed)
        .map(|pending| pending.operation.clone()))
}

pub(crate) fn preference_write_confirmed(
    identity: &BridgePreferenceWriteIdentity,
) -> Result<bool, BridgeReadError> {
    preference_operation(identity, |pending| Ok(pending.confirmed))
}

pub(crate) fn confirm_preference_observation(
    reply: crate::api::BridgePreferenceSaveReply,
    presentation: &str,
    operation: &str,
    expected: &crate::api::BridgeAppPreferences,
    readback: bool,
) -> Option<crate::api::BridgeAppPreferences> {
    let confirms = |snapshot: &crate::api::BridgePreferenceSaveObservation| {
        snapshot.presentation == presentation
            && snapshot.receipt_presentation.as_deref() == Some(presentation)
            && snapshot.receipt_operation.as_deref() == Some(operation)
    };
    let snapshot = reply
        .pushed
        .filter(|snapshot| {
            reply.events_at_request != reply.events_at_reply
                && snapshot.presentation == presentation
                && (readback || confirms(snapshot))
        })
        .or(reply.direct)
        .filter(confirms)?;
    let saved = crate::app_preferences::decode_snapshot(&snapshot.preferences).ok()?;
    (saved == *expected).then_some(saved)
}

pub(crate) fn reconcile_observation(
    presentation: &str,
    operation: &str,
    direct: Option<crate::api::BridgeBackupLocationObservation>,
    pushed: Option<crate::api::BridgeBackupLocationObservation>,
    intervening_event: bool,
    readback: bool,
) -> Reply {
    let confirms = |snapshot: &crate::api::BridgeBackupLocationObservation| {
        snapshot.presentation == presentation
            && snapshot.write.as_ref().is_some_and(|write| {
                write.presentation == presentation
                    && write.operation == operation
                    && write.path == snapshot.value.path
                    && write.is_default == snapshot.value.is_default
            })
    };
    let snapshot = pushed
        .filter(|snapshot| {
            intervening_event
                && snapshot.presentation == presentation
                && (readback || confirms(snapshot))
        })
        .or_else(|| direct.filter(|snapshot| snapshot.presentation == presentation));
    Reply {
        confirmed: snapshot.as_ref().is_some_and(confirms),
        value: snapshot.map(|observation| observation.value),
        cancelled: false,
    }
}

pub(crate) async fn change<A, AF, R, RF, C, CF>(
    original: Option<Location>,
    action: A,
    read: R,
    current: C,
) -> Option<Outcome>
where
    A: Fn() -> AF,
    AF: Future<Output = Reply>,
    R: Fn() -> RF,
    RF: Future<Output = Reply>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    if !current().await {
        return None;
    }
    let reply = action().await;
    if !current().await {
        return None;
    }
    if reply.confirmed
        && let Some(value) = reply.value
    {
        return Some(Outcome {
            value: Some(value),
            warning: Warning::None,
        });
    }
    if reply.cancelled && original.is_none() {
        return Some(Outcome {
            value: None,
            warning: Warning::None,
        });
    }
    let readback = crate::app_preferences::wait_for_observation(read()).await;
    if !current().await {
        return None;
    }
    if reply.cancelled {
        if let (Some(old), Some(value)) =
            (original.as_ref(), readback.and_then(|reply| reply.value))
            && old.path == value.path
            && old.is_default == value.is_default
        {
            return Some(Outcome {
                value: Some(value),
                warning: Warning::None,
            });
        }
        return Some(suspend(original, Warning::CancellationUnconfirmed));
    }
    if let Some(readback) = readback
        && let Some(value) = readback.value
    {
        return Some(Outcome {
            value: Some(value),
            warning: if readback.confirmed {
                Warning::None
            } else {
                Warning::ChangeUnconfirmed
            },
        });
    }
    Some(suspend(original, Warning::Unavailable))
}
fn suspend(value: Option<Location>, warning: Warning) -> Outcome {
    Outcome {
        value: value.map(|mut v| {
            v.can_change = false;
            v
        }),
        warning,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn run<T>(future: impl Future<Output = T>) -> T {
        let mut future = std::pin::pin!(future);
        let mut context = std::task::Context::from_waker(std::task::Waker::noop());
        match future.as_mut().poll(&mut context) {
            std::task::Poll::Ready(value) => value,
            std::task::Poll::Pending => panic!("fixture callback must be ready"),
        }
    }
    fn location(path: &str) -> Location {
        Location {
            is_default: false,
            path: path.into(),
            available: true,
            can_change: true,
        }
    }
    #[test]
    fn preference_reconciliation_requires_the_latest_receipt_for_this_operation() {
        use crate::api::{
            BridgePreferencePresentation, BridgePreferenceSaveObservation,
            BridgePreferenceSaveReply, confirm_preferences_save,
        };
        let reply = |operation: &str| BridgePreferenceSaveObservation {
            presentation: "window".into(),
            receipt_presentation: Some("window".into()),
            receipt_operation: Some(operation.into()),
            preferences: serde_json::to_string(&BridgeAppPreferences::default()).unwrap(),
        };
        let directory = tempfile::tempdir().unwrap();
        let directory = directory.path().to_str().unwrap();
        let path = std::path::Path::new(directory);
        crate::app_preferences::load(path, Some("{}"))
            .unwrap()
            .unwrap();
        let expected = BridgeAppPreferences {
            appearance: "dark".into(),
            ..BridgeAppPreferences::default()
        };
        let identity = BridgePreferenceWriteIdentity {
            presentation: "window".into(),
            operation: "closed-before-save".into(),
        };
        preference_window("window", true).unwrap();
        let backup = std::sync::Arc::new(SelectionState::new());
        begin_backup_location_write(
            "window",
            "backup",
            std::sync::Arc::downgrade(&backup),
            || backup.reserve_change(|_| Ok(())),
        )
        .unwrap();
        assert!(matches!(
            begin_preference_write(&identity, &expected),
            Err(BridgeReadError::Conflict)
        ));
        preference_window("window", false).unwrap();
        assert!(backup.can_change());
        preference_window("window", true).unwrap();
        let write = begin_preference_write(&identity, &expected).unwrap();
        let overlapping = BridgePreferenceWriteIdentity {
            presentation: "window".into(),
            operation: "overlapping-save".into(),
        };
        assert!(matches!(
            begin_preference_write(&overlapping, &expected),
            Err(BridgeReadError::Conflict)
        ));
        preference_window("window", false).unwrap();
        let revoked = futures::executor::block_on(BridgePreferencePresentation::create().write(
            directory.into(),
            expected,
            Some(BridgePreferenceWriteIdentity {
                presentation: identity.presentation.clone(),
                operation: identity.operation.clone(),
            }),
            || panic!("a revoked write must not notify the presentation"),
            |_, _| panic!("a revoked write must not publish effects"),
            false,
            false,
            false,
        ));
        assert!(matches!(revoked, Err(BridgeReadError::StaleEpoch)));
        assert!(
            crate::app_preferences::load(path, None).unwrap()
                == Some(BridgeAppPreferences::default())
        );
        drop(write);
        for (operation, close, partial) in [
            ("superseding-save", false, false),
            ("current-save", false, false),
            ("current-save", false, true),
            ("current-save", true, false),
        ] {
            preference_window("window", true).unwrap();
            let result = futures::executor::block_on(confirm_preferences_save(
                serde_json::to_string(&BridgeAppPreferences::default()).unwrap(),
                "window".into(),
                "current-save".into(),
                || {
                    let directory = directory.to_owned();
                    Box::pin(async move {
                        BridgePreferencePresentation::create()
                            .write(
                                directory,
                                BridgeAppPreferences::default(),
                                Some(BridgePreferenceWriteIdentity {
                                    presentation: "window".into(),
                                    operation: "current-save".into(),
                                }),
                                || Box::pin(async {}),
                                |_, _| panic!("no platform effects are configured"),
                                false,
                                false,
                                false,
                            )
                            .await
                            .unwrap();
                        None
                    })
                },
                || {
                    assert_eq!(
                        preference_receipt("window").unwrap().as_deref(),
                        Some("current-save")
                    );
                    if close {
                        preference_window("window", false).unwrap();
                    }
                    let mut pushed = reply(operation);
                    if partial {
                        pushed.preferences = "{}".into();
                    }
                    Box::pin(std::future::ready(Some(BridgePreferenceSaveReply {
                        direct: Some(reply("current-save")),
                        pushed: Some(pushed),
                        events_at_request: 1,
                        events_at_reply: 2,
                    })))
                },
                || Box::pin(async { true }),
            ));
            assert_eq!(
                result.is_ok(),
                operation == "current-save" && !close && !partial
            );
            preference_window("window", false).unwrap();
            assert!(preference_receipt("window").unwrap().is_none());
        }
    }

    #[test]
    fn newer_native_observation_must_match_the_requested_write_to_confirm_it() {
        use crate::api::{
            BridgeBackupLocationObservation as Observation, BridgeBackupLocationWrite,
        };
        let observation = |operation: &str, available| {
            let mut value = location("/synthetic/backup");
            value.available = available;
            Observation {
                presentation: "current".into(),
                write: Some(BridgeBackupLocationWrite {
                    presentation: "current".into(),
                    operation: operation.into(),
                    path: value.path.clone(),
                    is_default: value.is_default,
                }),
                value,
            }
        };
        for (operation, readback, confirmed, available) in [
            ("requested", false, true, false),
            ("older", false, true, true),
            ("older", true, false, false),
        ] {
            let reply = reconcile_observation(
                "current",
                "requested",
                Some(observation("requested", true)),
                Some(observation(operation, false)),
                true,
                readback,
            );
            assert_eq!(reply.confirmed, confirmed);
            assert_eq!(reply.value.unwrap().available, available);
        }

        let mut during_attempt = observation("requested", false);
        during_attempt.write = None;
        let reply = reconcile_observation(
            "current",
            "requested",
            Some(observation("requested", true)),
            Some(during_attempt),
            true,
            true,
        );
        assert!(!reply.confirmed);
        assert!(!reply.value.unwrap().available);
    }

    #[test]
    fn cancelled_picker_requires_same_location_before_reenabling_changes() {
        let result = run(change(
            Some(location("/old")),
            || async {
                Reply {
                    value: None,
                    confirmed: false,
                    cancelled: true,
                }
            },
            || async {
                Reply {
                    value: Some(location("/other")),
                    confirmed: false,
                    cancelled: false,
                }
            },
            || async { true },
        ))
        .unwrap();
        assert_eq!(result.warning, Warning::CancellationUnconfirmed);
        let value = result.value.unwrap();
        assert_eq!(value.path, "/old");
        assert!(!value.can_change);
    }
    #[test]
    fn missing_backup_readback_preserves_the_last_confirmed_location() {
        for cancelled in [false, true] {
            let result = futures::executor::block_on(change(
                Some(location("/old")),
                || {
                    std::future::ready(Reply {
                        value: None,
                        confirmed: false,
                        cancelled,
                    })
                },
                std::future::pending::<Reply>,
                || std::future::ready(true),
            ))
            .unwrap();
            assert_eq!(
                result.warning,
                if cancelled {
                    Warning::CancellationUnconfirmed
                } else {
                    Warning::Unavailable
                }
            );
            let location = result.value.unwrap();
            assert_eq!(location.path, "/old");
            assert!(!location.can_change);
        }
    }

    #[test]
    fn lost_reply_is_reconciled_once() {
        let result = run(change(
            Some(location("/old")),
            || async {
                Reply {
                    value: None,
                    confirmed: false,
                    cancelled: false,
                }
            },
            || async {
                Reply {
                    value: Some(location("/new")),
                    confirmed: true,
                    cancelled: false,
                }
            },
            || async { true },
        ))
        .unwrap();
        assert_eq!(result.warning, Warning::None);
        assert_eq!(result.value.unwrap().path, "/new");
    }

    #[test]
    fn quick_unlock_returns_unconfirmed_when_readback_never_replies() {
        use crate::api::{BridgeQuickUnlockConfirmation, confirm_quick_unlock_change};

        let result = futures::executor::block_on(confirm_quick_unlock_change(
            true,
            || Box::pin(std::future::ready(false)),
            || Box::pin(std::future::pending()),
            || Box::pin(std::future::ready(true)),
        ));
        assert_eq!(result, BridgeQuickUnlockConfirmation::Unconfirmed);
    }

    #[test]
    fn quick_unlock_dispatch_and_working_snapshots_wait_for_completion() {
        use crate::api::{
            BridgeQuickUnlockConfirmation as Confirmation, BridgeQuickUnlockObservation,
            confirm_quick_unlock_change,
        };

        for enabled in [false, true] {
            let dispatched = run(confirm_quick_unlock_change(
                enabled,
                || Box::pin(async { true }),
                || panic!("dispatch already reported a pending operation"),
                || Box::pin(async { true }),
            ));
            assert_eq!(dispatched, Confirmation::Pending);

            for (working, configured, expected) in [
                (true, !enabled, Confirmation::Pending),
                (true, enabled, Confirmation::Pending),
                (false, enabled, Confirmation::Confirmed),
                (false, !enabled, Confirmation::Failed),
            ] {
                let result = run(confirm_quick_unlock_change(
                    enabled,
                    || Box::pin(async { false }),
                    || {
                        Box::pin(async move {
                            Some(BridgeQuickUnlockObservation {
                                working,
                                configured,
                            })
                        })
                    },
                    || Box::pin(async { true }),
                ));
                assert_eq!(result, expected);
            }
        }
    }
}
