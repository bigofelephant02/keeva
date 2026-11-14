//! Shared confirmation of backup-location operations, including lost replies.
use crate::api::{
    BridgeBackupLocation as Location, BridgeBackupLocationReply as Reply,
    BridgeBackupLocationResult as Outcome, BridgeBackupLocationWarning as Warning,
};
use std::future::Future;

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
}
