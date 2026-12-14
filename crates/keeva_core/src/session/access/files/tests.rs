use super::*;
use crate::diagnostics::{
    DIAGNOSTICS_DIR_NAME, DIAGNOSTICS_FILE_NAME, DiagnosticOp, DiagnosticRecord, DiagnosticStage,
};
use crate::http::{
    HttpMethod, HttpTransport, HttpWireFailure, HttpWireRequest, HttpWireResponse, SliceWireBody,
};
use crate::remote::{SourceSelection, VaultSource};
use crate::session::tests::{PASSWORD, fixture, unlock_fixture};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

struct MemWebDav {
    etag: Arc<Mutex<&'static str>>,
    body: Arc<Mutex<Vec<u8>>>,
}

impl HttpTransport for MemWebDav {
    fn send_once(
        &self,
        request: &HttpWireRequest<'_>,
    ) -> Result<HttpWireResponse, HttpWireFailure> {
        match request.method {
            HttpMethod::Get => Ok(HttpWireResponse {
                status: 200,
                headers: vec![(
                    "ETag".into(),
                    Zeroizing::new(format!("\"{}\"", *self.etag.lock().unwrap()).into()),
                )],
                body: Box::new(SliceWireBody::new(Zeroizing::new(
                    self.body.lock().unwrap().clone(),
                ))),
            }),
            HttpMethod::Put => {
                *self.body.lock().unwrap() = request.body.to_vec();
                *self.etag.lock().unwrap() = "v3";
                Ok(HttpWireResponse {
                    status: 200,
                    headers: Vec::new(),
                    body: Box::new(SliceWireBody::new(Zeroizing::new(Vec::new()))),
                })
            }
            HttpMethod::Propfind => Ok(HttpWireResponse {
                status: 207,
                headers: Vec::new(),
                body: Box::new(SliceWireBody::new(Zeroizing::new(
                    b"<?xml version=\"1.0\"?><D:multistatus xmlns:D=\"DAV:\"/>".to_vec(),
                ))),
            }),
            _ => unreachable!("unexpected method"),
        }
    }
}

fn drive_remote(
    core: &Core,
    transport: &MemWebDav,
    mut reply: Reply,
    keychain: &mut HashMap<String, Zeroizing<Vec<u8>>>,
) -> Vec<Event> {
    let mut events = Vec::new();
    loop {
        events.append(&mut reply.events);
        if !reply.effects.is_empty() {
            let effect = reply.effects.remove(0);
            match effect {
                Effect::KeychainPut {
                    token,
                    account,
                    bytes,
                    ..
                } => {
                    assert!(core.claim_effect(token));
                    keychain.insert(account, bytes);
                    reply.append(core.report(
                        Outcome::KeychainStored {
                            token,
                            result: Ok(()),
                        },
                        0,
                    ));
                }
                Effect::KeychainGet { token, account, .. } => {
                    let result = keychain
                        .get(&account)
                        .cloned()
                        .ok_or(KeychainError::NotFound);
                    reply.append(core.report(Outcome::KeychainRead { token, result }, 0));
                }
                _ => {}
            }
        } else if !reply.http_tasks.is_empty() {
            let spec = reply.http_tasks.remove(0);
            assert!(core.claim_effect(spec.token) || !spec.mutating);
            reply.append(core.run_http_task(spec.token, transport, 0));
        } else {
            break;
        }
    }
    events
}

fn setup_webdav_vault(
    dir: &std::path::Path,
) -> (Core, MemWebDav, HashMap<String, Zeroizing<Vec<u8>>>, String) {
    let core = Core::new();
    core.start(dir.to_owned());
    let transport = MemWebDav {
        etag: Arc::new(Mutex::new("v1")),
        body: Arc::new(Mutex::new(fixture())),
    };
    let mut keychain = HashMap::new();
    let add = core
        .add_webdav_connection(
            "SynWebDAV".into(),
            "https://webdav.synthetic.invalid".into(),
            Zeroizing::new("user".into()),
            Zeroizing::new("pass".into()),
        )
        .unwrap();
    let events = drive_remote(&core, &transport, add, &mut keychain);
    let conn_id = events
        .into_iter()
        .find_map(|e| match e {
            Event::ConnectionAdded { id } => Some(id),
            _ => None,
        })
        .unwrap();
    let open = core
        .open_remote_vault(
            SourceSelection {
                source: VaultSource::WebDav {
                    connection_id: conn_id,
                    remote_path: "/syn.kdbx".into(),
                },
                display_name: Some("syn.kdbx".into()),
                directory: Some("/".into()),
                writable: None,
            },
            0,
        )
        .unwrap();
    drive_remote(&core, &transport, open, &mut keychain);
    let id = core.access_view().target.unwrap().id;
    // Clear `inspected_remote` and advance remote ETag so unlock exercises both cache + recent store.
    drive_remote(&core, &transport, core.lock(), &mut keychain);
    *transport.etag.lock().unwrap() = "v2";
    (core, transport, keychain, id)
}

#[test]
fn publish_unlock_persists_cache_and_recent_outside_state_lock() {
    let dir = tempfile::tempdir().unwrap();
    let (core, transport, mut keychain, id) = setup_webdav_vault(dir.path());
    let observed = Arc::new(Mutex::new(Vec::<(DiskPersistHookPoint, bool)>::new()));
    let observed_ref = Arc::clone(&observed);

    let events = with_disk_persist_hook(
        move |point, core| {
            observed_ref
                .lock()
                .unwrap()
                .push((point, core.state.try_lock().is_ok()));
        },
        || {
            let reply = core.submit_access_at(
                AccessIntent::UnlockWithPassword {
                    id: id.clone(),
                    secret: Zeroizing::new(PASSWORD.into()),
                },
                0,
            );
            drive_remote(&core, &transport, reply, &mut keychain)
        },
    );

    assert!(events.contains(&Event::Unlocked));
    let recorded = observed.lock().unwrap();
    assert_eq!(
        recorded.as_slice(),
        &[
            (DiskPersistHookPoint::RemoteCachePut, true),
            (DiskPersistHookPoint::RecentStoreEntry, true),
        ]
    );
    assert_eq!(
        core.with(|s| s.access.target.as_ref().unwrap().remote_version.clone()),
        Some(RemoteVersion("\"v2\"".into()))
    );
}

#[test]
fn publish_unlock_revokes_off_lock_write_when_locked_during_cache_persist() {
    let dir = tempfile::tempdir().unwrap();
    let (core, transport, mut keychain, id) = setup_webdav_vault(dir.path());
    let points = Arc::new(Mutex::new(Vec::<DiskPersistHookPoint>::new()));
    let points_ref = Arc::clone(&points);

    let events = with_disk_persist_hook(
        move |point, core| {
            points_ref.lock().unwrap().push(point);
            if point == DiskPersistHookPoint::RemoteCachePut {
                assert!(
                    core.state.try_lock().is_ok(),
                    "state mutex must not be held"
                );
                core.lock();
            }
        },
        || {
            let reply = core.submit_access_at(
                AccessIntent::UnlockWithPassword {
                    id: id.clone(),
                    secret: Zeroizing::new(PASSWORD.into()),
                },
                0,
            );
            drive_remote(&core, &transport, reply, &mut keychain)
        },
    );

    assert!(!events.contains(&Event::Unlocked));
    assert_eq!(core.access_view().phase, AccessPhase::Locked);
    assert_eq!(
        points.lock().unwrap().as_slice(),
        &[DiskPersistHookPoint::RemoteCachePut]
    );
    assert_eq!(
        core.with(|s| s.access.target.as_ref().unwrap().remote_version.clone()),
        Some(RemoteVersion("\"v1\"".into()))
    );
}

#[test]
fn publish_unlock_revokes_write_when_switched_to_another_vault_mid_persist() {
    let dir = tempfile::tempdir().unwrap();
    let (core, transport, mut keychain, id) = setup_webdav_vault(dir.path());
    let second_path = dir.path().join("other.kdbx");
    std::fs::write(&second_path, fixture()).unwrap();
    let open_second = core.submit_access_at(AccessIntent::OpenFile, 0);
    let pick_token = open_second
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::PickOpenFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    let picked = core.report(
        Outcome::OpenFilePicked {
            token: pick_token,
            result: Ok(Some(FileSelection {
                reference: "other-ref".into(),
                display_name: Some("other.kdbx".into()),
                directory: None,
                writable: Some(true),
            })),
        },
        0,
    );
    let read_token = picked
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(fixture()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "other-id".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    let second_id = core.access_view().target.unwrap().id;
    assert_ne!(second_id, id);
    core.submit_access_at(AccessIntent::SelectRecent(id.clone()), 0);

    let points = Arc::new(Mutex::new(Vec::<DiskPersistHookPoint>::new()));
    let points_ref = Arc::clone(&points);
    let second_id_hook = second_id.clone();
    let events = with_disk_persist_hook(
        move |point, core| {
            points_ref.lock().unwrap().push(point);
            if point == DiskPersistHookPoint::RemoteCachePut {
                assert!(
                    core.state.try_lock().is_ok(),
                    "state mutex must not be held"
                );
                core.submit_access_at(AccessIntent::SelectRecent(second_id_hook.clone()), 0);
            }
        },
        || {
            let reply = core.submit_access_at(
                AccessIntent::UnlockWithPassword {
                    id: id.clone(),
                    secret: Zeroizing::new(PASSWORD.into()),
                },
                0,
            );
            drive_remote(&core, &transport, reply, &mut keychain)
        },
    );

    assert!(!events.contains(&Event::Unlocked));
    assert_eq!(core.access_view().phase, AccessPhase::Locked);
    assert_eq!(core.access_view().target.unwrap().id, second_id);
    assert_eq!(
        points.lock().unwrap().as_slice(),
        &[DiskPersistHookPoint::RemoteCachePut]
    );
}

#[test]
fn read_diagnosed_does_not_repeat_header_preflight_during_unlock() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    assert!(core.set_diagnostic_logging_enabled(true));
    unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);

    let raw = std::fs::read_to_string(
        dir.path()
            .join(DIAGNOSTICS_DIR_NAME)
            .join(DIAGNOSTICS_FILE_NAME),
    )
    .unwrap();
    let logs: Vec<DiagnosticRecord> = raw
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert!(
        logs.iter()
            .any(|r| { r.op == DiagnosticOp::OpenVault && r.stage == DiagnosticStage::Preflight })
    );
    assert!(
        !logs.iter().any(|r| {
            r.op == DiagnosticOp::UnlockPassword
                && matches!(
                    r.stage,
                    DiagnosticStage::Preflight
                        | DiagnosticStage::PreflightHeader
                        | DiagnosticStage::PreflightVersion
                        | DiagnosticStage::PreflightKdf
                )
        }),
        "Unlock must not re-run header/KDF preflight"
    );
}
