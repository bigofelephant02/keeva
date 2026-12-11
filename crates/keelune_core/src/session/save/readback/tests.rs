use super::super::super::access::{DiskPersistHookPoint, with_disk_persist_hook};
use super::super::super::{Core, Effect, Event as SessionEvent, Reply};
use super::super::Event;
use crate::http::{
    HttpMethod, HttpTransport, HttpWireFailure, HttpWireRequest, HttpWireResponse, SliceWireBody,
};
use crate::remote::{RemoteVersion, SourceSelection, VaultSource};
use crate::session::tests::{PASSWORD, fixture};
use keelune_platform::{KeychainError, Outcome};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use zeroize::Zeroizing;

struct MemWebDav {
    etag: Arc<Mutex<String>>,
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
                    Zeroizing::new(format!("\"{}\"", self.etag.lock().unwrap()).into()),
                )],
                body: Box::new(SliceWireBody::new(Zeroizing::new(
                    self.body.lock().unwrap().clone(),
                ))),
            }),
            HttpMethod::Put => {
                *self.body.lock().unwrap() = request.body.to_vec();
                *self.etag.lock().unwrap() = "v2".into();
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

fn drive(
    core: &Core,
    transport: &MemWebDav,
    mut reply: Reply,
    keychain: &mut HashMap<String, Zeroizing<Vec<u8>>>,
) -> Vec<SessionEvent> {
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

fn setup_unlocked_webdav(
    dir: &std::path::Path,
) -> (Core, MemWebDav, HashMap<String, Zeroizing<Vec<u8>>>, String) {
    let core = Core::new();
    core.start(dir.to_owned());
    let transport = MemWebDav {
        etag: Arc::new(Mutex::new("v1".into())),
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
    let events = drive(&core, &transport, add, &mut keychain);
    let conn_id = events
        .into_iter()
        .find_map(|e| match e {
            SessionEvent::ConnectionAdded { id } => Some(id),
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
    drive(&core, &transport, open, &mut keychain);
    let id = core.access_view().target.unwrap().id;
    let unlock = core.submit_access_at(
        crate::session::access::AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(PASSWORD.into()),
        },
        0,
    );
    let unlocked = drive(&core, &transport, unlock, &mut keychain);
    assert!(unlocked.contains(&SessionEvent::Unlocked));
    let session = core.workspace_start(1).unwrap().session;
    (core, transport, keychain, session)
}

#[test]
fn complete_published_read_persists_cache_and_recent_outside_state_lock() {
    let dir = tempfile::tempdir().unwrap();
    let (core, transport, mut keychain, session) = setup_unlocked_webdav(dir.path());
    let preview = core
        .preview_library_settings(
            &session,
            super::super::LibrarySettingsEdit {
                name: Some("Updated Vault".into()),
                history_enabled: None,
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    let save_reply = core
        .request_library_settings_save(&session, preview.reference, false)
        .unwrap();
    let observed = Arc::new(Mutex::new(Vec::<(DiskPersistHookPoint, bool)>::new()));
    let observed_ref = Arc::clone(&observed);

    let events = with_disk_persist_hook(
        move |point, core| {
            observed_ref
                .lock()
                .unwrap()
                .push((point, core.state.try_lock().is_ok()));
        },
        || drive(&core, &transport, save_reply, &mut keychain),
    );

    assert!(
        events.contains(&SessionEvent::Save(Event::LibrarySettingsSaved {
            reference: preview.reference,
        }))
    );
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
fn complete_published_read_revokes_commit_when_locked_during_cache_persist() {
    let dir = tempfile::tempdir().unwrap();
    let (core, transport, mut keychain, session) = setup_unlocked_webdav(dir.path());
    let preview = core
        .preview_library_settings(
            &session,
            super::super::LibrarySettingsEdit {
                name: Some("Updated Vault".into()),
                history_enabled: None,
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    let save_reply = core
        .request_library_settings_save(&session, preview.reference, false)
        .unwrap();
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
        || drive(&core, &transport, save_reply, &mut keychain),
    );

    assert!(
        !events
            .iter()
            .any(|e| matches!(e, SessionEvent::Save(Event::LibrarySettingsSaved { .. })))
    );
    assert_eq!(
        core.access_view().phase,
        crate::session::access::AccessPhase::Locked
    );
    assert_eq!(
        points.lock().unwrap().as_slice(),
        &[DiskPersistHookPoint::RemoteCachePut]
    );
}
