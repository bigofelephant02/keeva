//! Wire adapter for an authenticated macOS Native Messaging connection.
use super::{KlSessionToken, SessionToken, Status, guard, hosts};
use serde::{Deserialize, Serialize};
use std::{cell::Cell, ffi::c_void, time::Instant};
use vault_application::autofill::{Autofill, Candidate, LoginForm, LoginTarget};
use vault_domain::CoreError;
use zeroize::Zeroizing;

const MAX_REQUEST: usize = 16 * 1024;
const MAX_RESPONSE: usize = 256 * 1024;

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "camelCase", deny_unknown_fields)]
enum Request {
    Status,
    Prepare {
        origin: String,
        document: String,
        revision: u64,
        witness: String,
        #[serde(default)]
        forms: Vec<LoginForm>,
    },
    Consume {
        request: String,
        choice: usize,
        origin: String,
        document: String,
        revision: u64,
        witness: String,
        #[serde(default)]
        forms: Vec<LoginForm>,
    },
    Finish {
        request: String,
        applied: bool,
    },
}

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "camelCase")]
enum Response<'a> {
    Ready,
    Offer {
        request: String,
        candidates: Vec<Candidate>,
    },
    Credential {
        login: LoginTarget,
        username: &'a str,
        password: &'a str,
    },
    Filled,
    TargetChanged,
    Denied {
        reason: &'static str,
    },
}

type Reply = unsafe extern "C" fn(*mut c_void, *const u8, usize) -> bool;

fn respond(
    flow: &mut Autofill,
    owner: u64,
    token: SessionToken,
    request: Request,
    mut reply: impl FnMut(Response<'_>) -> Result<(), CoreError>,
) -> Result<(), CoreError> {
    if owner == 0 || token.handle == 0 {
        *flow = Autofill::default();
        return Err(CoreError::Locked);
    }
    let host = hosts().get(owner)?;
    match request {
        Request::Status => {
            host.session_revision(token)?;
            reply(Response::Ready)
        }
        Request::Prepare {
            origin,
            document,
            revision,
            witness,
            forms,
        } => {
            let target = flow.observe_target(&origin, document, revision, witness, &forms)?;
            flow.prepare(
                &host,
                token,
                target,
                Instant::now(),
                |offer| {
                    reply(Response::Offer {
                        request: offer.request.to_string(),
                        candidates: offer.candidates,
                    })
                },
            )
        },
        Request::Consume {
            request,
            choice,
            origin,
            document,
            revision,
            witness,
            forms,
        } => {
            let request = request.parse().map_err(|_| CoreError::InvalidArgument)?;
            let target = flow.observe_target(&origin, document, revision, witness, &forms)?;
            flow.consume(
                &host,
                token,
                request,
                choice,
                &target,
                Instant::now(),
                |credential| {
                    reply(Response::Credential {
                        login: target.login(),
                        username: &credential.username,
                        password: &credential.password,
                    })
                },
            )
        }
        Request::Finish { request, applied } => {
            let request = request.parse().map_err(|_| CoreError::InvalidArgument)?;
            flow.finish(&host, token, request, applied, |applied| {
                reply(if applied {
                    Response::Filled
                } else {
                    Response::TargetChanged
                })
            })
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_chrome_fill_connection() -> *mut c_void {
    Box::into_raw(Box::new(Autofill::default())).cast()
}

/// Safety: the connection was returned by kl_chrome_fill_connection and has
/// no active call. It is consumed exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_chrome_fill_close(connection: *mut c_void) {
    if !connection.is_null() {
        drop(unsafe { Box::from_raw(connection.cast::<Autofill>()) });
    }
}

/// Safety: one caller per live connection. Request and callback are borrowed
/// for the call. The callback must never block, retain memory, or reenter Core.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_chrome_fill_request(
    connection: *mut c_void,
    owner: u64,
    token: KlSessionToken,
    data: *const u8,
    length: usize,
    callback: Option<Reply>,
    context: *mut c_void,
) -> u32 {
    guard(|| {
        let flow =
            unsafe { connection.cast::<Autofill>().as_mut() }.ok_or(Status::InvalidArgument)?;
        let callback = callback.ok_or(Status::InvalidArgument)?;
        let data = unsafe { super::bytes(data, length, MAX_REQUEST)? };
        let request = serde_json::from_slice(data).map_err(|_| Status::InvalidArgument)?;
        let token = SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        };
        let attempted = Cell::new(false);
        let mut reply = |response: Response<'_>| {
            let bytes =
                Zeroizing::new(serde_json::to_vec(&response).map_err(|_| CoreError::Internal)?);
            if bytes.len() > MAX_RESPONSE {
                return Err(CoreError::ResourceLimit);
            }
            attempted.set(true);
            if !unsafe { callback(context, bytes.as_ptr(), bytes.len()) } {
                return Err(CoreError::Internal);
            }
            Ok(())
        };
        if let Err(error) = respond(flow, owner, token, request, &mut reply) {
            if attempted.get() {
                return Err(Status::Internal);
            }
            let reason = match error {
                CoreError::Locked | CoreError::StaleEpoch | CoreError::InvalidHandle => "revoked",
                CoreError::NotFound => "noRequest",
                CoreError::Conflict => "changed",
                CoreError::UnsupportedFormat => "targetUnavailable",
                _ => "rejected",
            };
            reply(Response::Denied { reason }).map_err(Status::from)?;
        }
        Ok(())
    })
}
