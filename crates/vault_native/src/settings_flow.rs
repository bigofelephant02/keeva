//! Shared confirmation of backup-location operations, including lost replies.
use crate::api::{
    BridgeBackupLocation as Location, BridgeBackupLocationReply as Reply,
    BridgeBackupLocationResult as Outcome, BridgeBackupLocationWarning as Warning,
};
use std::future::Future;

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
    let readback = read().await;
    if !current().await {
        return None;
    }
    if reply.cancelled {
        if let (Some(old), Some(value)) = (original.as_ref(), readback.value)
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
    if let Some(value) = readback.value {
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
    fn newer_native_observation_must_match_the_requested_write_to_confirm_it() {
        use crate::api::{BridgeBackupLocationObservation as Observation, BridgeBackupLocationWrite};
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
                    || Box::pin(async move { Some(BridgeQuickUnlockObservation { working, configured }) }),
                    || Box::pin(async { true }),
                ));
                assert_eq!(result, expected);
            }
        }
    }
}
