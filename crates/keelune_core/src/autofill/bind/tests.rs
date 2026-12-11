use super::*;
use crate::autofill::EXTENSION_ORIGIN;
use crate::{WebTotpBindConfirm, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use serde_json::{Value, json};
use snow::{Builder, TransportState};
use std::sync::atomic::{AtomicU64, Ordering};

struct FakeClock(AtomicU64);

impl FakeClock {
    fn new(ms: u64) -> Self {
        Self(AtomicU64::new(ms))
    }
    fn advance(&self, delta_ms: u64) {
        self.0.fetch_add(delta_ms, Ordering::SeqCst);
    }
}

impl crate::Clock for FakeClock {
    fn wall_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }
    fn monotonic_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }
}

fn packet(kind: &str, cipher: &[u8]) -> Vec<u8> {
    serde_json::to_vec(&json!({"v":1,"kind":kind,"body":URL_SAFE_NO_PAD.encode(cipher)})).unwrap()
}

fn body(bytes: &[u8]) -> Vec<u8> {
    let envelope: Value = serde_json::from_slice(bytes).unwrap();
    URL_SAFE_NO_PAD
        .decode(envelope["body"].as_str().unwrap())
        .unwrap()
}

fn send(client: &mut TransportState, payload: Value) -> Vec<u8> {
    let plain = Zeroizing::new(serde_json::to_vec(&payload).unwrap());
    let mut cipher = vec![0; plain.len() + 16];
    let size = client.write_message(&plain, &mut cipher).unwrap();
    packet("transport", &cipher[..size])
}

fn read_frame(client: &mut TransportState, frame: &[u8]) -> Value {
    let cipher = body(frame);
    let mut plain = Zeroizing::new(vec![0; cipher.len()]);
    let size = client.read_message(&cipher, &mut plain).unwrap();
    serde_json::from_slice(&plain[..size]).unwrap()
}

fn pair(core: &Core, clock: Arc<dyn crate::Clock>) -> (Connection, Identity, TransportState) {
    let identity = Identity::generate().unwrap();
    let mut conn = Connection::new(&identity, clock).unwrap();
    let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
    let mut hs = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap())
        .local_private_key(&[0x55; 32])
        .unwrap()
        .prologue(prologue.as_bytes())
        .unwrap()
        .build_initiator()
        .unwrap();
    let mut buf = [0u8; 256];
    let size = hs.write_message(&31u32.to_be_bytes(), &mut buf).unwrap();
    let step = conn
        .receive(&packet("handshake", &buf[..size]), &identity, core, 1_000)
        .unwrap();
    hs.read_message(&body(&step.outbound[0]), &mut buf).unwrap();
    let size = hs.write_message(&[], &mut buf).unwrap();
    conn.receive(&packet("handshake", &buf[..size]), &identity, core, 1_000)
        .unwrap();
    let mut client = hs.into_transport_mode().unwrap();

    let step = conn
        .receive(
            &send(&mut client, json!({"type":"auth","pinned":false})),
            &identity,
            core,
            1_000,
        )
        .unwrap();
    read_frame(&mut client, &step.outbound[0]);

    let step = conn
        .receive(
            &send(&mut client, json!({"type":"pairRequest"})),
            &identity,
            core,
            1_000,
        )
        .unwrap();
    let prompt = step.pairing.unwrap();
    let step = conn.approve(&prompt.pairing_id).unwrap();
    read_frame(&mut client, &step.outbound[0]);

    let step = conn
        .receive(
            &send(&mut client, json!({"type":"pairAck"})),
            &identity,
            core,
            1_000,
        )
        .unwrap();
    let saved = Identity::decode(&step.persist.unwrap().encode()).unwrap();
    let step = conn.finish_pairing(&saved, core).unwrap();
    for frame in step.outbound {
        read_frame(&mut client, &frame);
    }
    (conn, saved, client)
}

fn req_id(seq: u8) -> String {
    URL_SAFE_NO_PAD.encode([seq; 16])
}

fn ctx() -> Value {
    json!({
        "tabId": 1,
        "frameId": 0,
        "documentId": "doc",
        "topDocumentId": "doc",
        "topOrigin": "https://example.invalid",
        "frameOrigin": "https://example.invalid"
    })
}

#[test]
fn receive_web_split_preserves_state_transitions_typed_upload_errors_and_clock() {
    let now = 59_000;
    let clock = Arc::new(FakeClock::new(1_000));
    let core = Core::with_config_and_clock(crate::CoreConfig::default(), clock.clone());
    let dir = tempfile::tempdir().unwrap();
    core.start(dir.path().into());
    let (mut conn, identity, mut client) = pair(&core, clock.clone());

    // 1. Unavailable vault returns "unavailable".
    let begin_unavailable = send(
        &mut client,
        json!({
            "type": "webTotpBegin",
            "requestId": req_id(1),
            "context": ctx(),
            "pageUrl": "https://example.invalid/totp",
            "totalBytes": 3,
            "chunkCount": 1,
            "mime": "image/png"
        }),
    );
    let step = conn
        .receive(&begin_unavailable, &identity, &core, now)
        .unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["code"],
        "unavailable"
    );

    // Unlock vault, then lock it to test Locked -> Unlock -> Resume -> Chunk -> Decode -> Cancel.
    crate::session::tests::unlock_fixture(
        &core,
        dir.path(),
        &crate::session::tests::fixture(),
        crate::session::tests::PASSWORD,
        now,
    );
    core.lock();

    let begin_locked = send(
        &mut client,
        json!({
            "type": "webTotpBegin",
            "requestId": req_id(2),
            "context": ctx(),
            "pageUrl": "https://example.invalid/totp",
            "totalBytes": 3,
            "chunkCount": 2,
            "mime": "image/png"
        }),
    );
    let step = conn.receive(&begin_locked, &identity, &core, now).unwrap();
    assert_eq!(read_frame(&mut client, &step.outbound[0])["type"], "locked");

    let unlock_msg = send(
        &mut client,
        json!({"type": "unlock", "requestId": req_id(2), "context": ctx()}),
    );
    let step = conn.receive(&unlock_msg, &identity, &core, now).unwrap();
    assert!(step.activate_window);
    assert!(step.outbound.is_empty());

    let vault_id = core.access_view().target.unwrap().id;
    let read = core.submit_access_at(
        crate::AccessIntent::UnlockWithPassword {
            id: vault_id,
            secret: Zeroizing::new(crate::session::tests::PASSWORD.into()),
        },
        0,
    );
    let read_token = read
        .effects
        .into_iter()
        .find_map(|effect| match effect {
            crate::Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    core.report(
        crate::Outcome::FileRead {
            token: read_token,
            result: Ok(crate::FileRead {
                bytes: Zeroizing::new(std::fs::read(dir.path().join("fixture.kdbx")).unwrap()),
                identity: Some(crate::FileIdentity {
                    scope: "test".into(),
                    value: "fixture".into(),
                }),
                writable: Some(true),
            }),
        },
        now,
    );

    let step = conn.resume(&identity, &core, now).unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["type"],
        "webTotpReady"
    );

    // Chunk 0 -> ack, Chunk 1 -> decode outside lock with FakeClock start.
    let chunk_0 = send(
        &mut client,
        json!({"type":"webTotpChunk","requestId":req_id(2),"index":0,"data":"AQ"}),
    );
    let step = conn.receive(&chunk_0, &identity, &core, now).unwrap();
    assert_eq!(read_frame(&mut client, &step.outbound[0])["nextIndex"], 1);
    assert!(step.decode.is_none());

    clock.advance(250);
    let chunk_1 = send(
        &mut client,
        json!({"type":"webTotpChunk","requestId":req_id(2),"index":1,"data":"AgM"}),
    );
    let step = conn.receive(&chunk_1, &identity, &core, now).unwrap();
    let decode = step
        .decode
        .expect("final chunk schedules decode outside state lock");
    assert_eq!(decode.started_monotonic_ms, 1_250);
    assert_eq!(decode.bytes.as_slice(), &[1, 2, 3]);

    // Cancel clears active capture and emits cancelled wire response.
    let cancel = send(&mut client, json!({"type":"cancel","requestId":req_id(2)}));
    let step = conn.receive(&cancel, &identity, &core, now).unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["code"],
        "cancelled"
    );

    // Open state: typed Upload errors map to exact wire codes; monotonic timeout works.
    for (seq, total, mime, expected) in [
        (3, 2_097_153usize, "image/png", "tooLarge"),
        (4, 1usize, "image/gif", "unsupportedFormat"),
        (5, 0usize, "image/png", "invalidUpload"),
    ] {
        let begin_bad = send(
            &mut client,
            json!({
                "type": "webTotpBegin",
                "requestId": req_id(seq),
                "context": ctx(),
                "pageUrl": "https://example.invalid/totp",
                "totalBytes": total,
                "chunkCount": 1,
                "mime": mime
            }),
        );
        let step = conn.receive(&begin_bad, &identity, &core, now).unwrap();
        assert_eq!(read_frame(&mut client, &step.outbound[0])["code"], expected);
    }

    let begin_timeout = send(
        &mut client,
        json!({
            "type": "webTotpBegin",
            "requestId": req_id(6),
            "context": ctx(),
            "pageUrl": "https://example.invalid/totp",
            "totalBytes": 1,
            "chunkCount": 1,
            "mime": "image/png"
        }),
    );
    let step = conn.receive(&begin_timeout, &identity, &core, now).unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["type"],
        "webTotpAck"
    );

    clock.advance(crate::autofill::web_totp::UPLOAD_TIMEOUT_MS);
    let expired_chunk = send(
        &mut client,
        json!({"type":"webTotpChunk","requestId":req_id(6),"index":0,"data":"AQ"}),
    );
    let step = conn
        .receive(&expired_chunk, &identity, &core, now + 1)
        .unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["code"],
        "timeout"
    );
    let view = conn.web_view(&core, now as i64).unwrap();
    assert!(matches!(
        view.phase,
        WebTotpBindPhase::Failed {
            error: WebTotpBindError::Timeout
        }
    ));
}

#[test]
fn web_reply_right_sizes_ipc_buffer_without_relaxing_wire_limit() {
    let small = encode_web_envelope("req-1", Response::WebTotpAck { next_index: 1 }).unwrap();
    assert!(small.capacity() < 512);
    let rel = encode_web_envelope(
        "req-1",
        Response::WebTotpReleased {
            fields: TotpField { totp: "123456" },
        },
    )
    .unwrap();
    assert!(rel.capacity() < 512);
    let oversized_id = "a".repeat(crate::autofill::requests::MAX_PLAINTEXT);
    assert!(encode_web_envelope(&oversized_id, Response::Locked).is_err());
}

#[test]
fn web_totp_bind_view_and_can_save_project_exact_core_save_validation() {
    let now = 59_000u64;
    let clock = Arc::new(FakeClock::new(1_000));
    let core = Core::with_config_and_clock(crate::CoreConfig::default(), clock.clone());
    let dir = tempfile::tempdir().unwrap();
    core.start(dir.path().into());
    crate::session::tests::unlock_fixture(
        &core,
        dir.path(),
        &crate::session::tests::fixture(),
        crate::session::tests::PASSWORD,
        now,
    );
    let (mut conn, identity, mut client) = pair(&core, clock.clone());

    // Start a cross-site iframe capture so NewLogin also tests cross_site_confirmed gate.
    let mut cross_ctx = ctx();
    cross_ctx["frameId"] = json!(1);
    cross_ctx["documentId"] = json!("iframe-doc");
    cross_ctx["topOrigin"] = json!("https://top.invalid");
    let begin_msg = send(
        &mut client,
        json!({
            "type": "webTotpBegin",
            "requestId": req_id(9),
            "context": cross_ctx,
            "pageUrl": "https://example.invalid/totp",
            "totalBytes": 3,
            "chunkCount": 1,
            "mime": "image/png"
        }),
    );
    let step = conn.receive(&begin_msg, &identity, &core, now).unwrap();
    assert_eq!(
        read_frame(&mut client, &step.outbound[0])["type"],
        "webTotpAck"
    );

    let chunk_msg = send(
        &mut client,
        json!({"type":"webTotpChunk","requestId":req_id(9),"index":0,"data":"AQID"}),
    );
    let step = conn.receive(&chunk_msg, &identity, &core, now).unwrap();
    let job = step.decode.expect("final chunk emits decode job");
    let decoded = crate::totp::qr::DecodedTotp {
        uri: Zeroizing::new("otpauth://totp/Example:user?secret=JBSWY3DPEHPK3PXP".into()),
        issuer: Some("Example".into()),
        account: "user".into(),
        digits: 6,
        period: 30,
    };
    let _ = conn
        .finish_web_decode(&job, &identity, &core, Ok(decoded), now)
        .unwrap();

    let view = conn.web_view(&core, now as i64).unwrap();
    assert!(matches!(view.phase, WebTotpBindPhase::PendingConfirm));
    assert!(view.cross_site_iframe);
    // Must NOT disable pending actions that merely await user input or confirmation checkboxes.
    assert!(view.can_save);

    let existing = &view.entries[0];
    assert!(existing.requires_cross_site_confirm);
    assert!(!conn.can_save_web(
        &core,
        &WebTotpBindConfirm {
            bind_id: view.bind_id.clone(),
            target: WebTotpBindTarget::Existing {
                entry: existing.entry.clone(),
            },
            overwrite_confirmed: true,
            cross_site_confirmed: false,
        },
        now,
    ));
    assert!(conn.can_save_web(
        &core,
        &WebTotpBindConfirm {
            bind_id: view.bind_id.clone(),
            target: WebTotpBindTarget::Existing {
                entry: existing.entry.clone(),
            },
            overwrite_confirmed: true,
            cross_site_confirmed: true,
        },
        now,
    ));

    // NewLogin validation matches confirm_web validator without divergence.
    let empty_title = WebTotpBindConfirm {
        bind_id: view.bind_id.clone(),
        target: WebTotpBindTarget::NewLogin {
            title: "   ".into(),
            username: "user".into(),
            url: "https://example.invalid/totp".into(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: true,
    };
    assert!(!conn.can_save_web(&core, &empty_title, now));

    let bad_url = WebTotpBindConfirm {
        bind_id: view.bind_id.clone(),
        target: WebTotpBindTarget::NewLogin {
            title: "Valid".into(),
            username: "user".into(),
            url: "ftp://example.invalid/totp".into(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: true,
    };
    assert!(!conn.can_save_web(&core, &bad_url, now));

    let valid_new = WebTotpBindConfirm {
        bind_id: view.bind_id.clone(),
        target: WebTotpBindTarget::NewLogin {
            title: "Valid".into(),
            username: "user".into(),
            url: "https://example.invalid/totp".into(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: true,
    };
    assert!(conn.can_save_web(&core, &valid_new, now));
    assert!(!conn.can_save_web(
        &core,
        &WebTotpBindConfirm {
            cross_site_confirmed: false,
            ..valid_new.clone()
        },
        now,
    ));

    // Active edit draft blocks saving via shared `eligible` check.
    let ws = core.workspace_start(1).unwrap().session;
    let _draft = core
        .begin_draft(
            &ws,
            crate::draft::Target::New {
                template: crate::draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let blocked_view = conn.web_view(&core, now as i64).unwrap();
    assert!(!blocked_view.can_save);
    assert!(!conn.can_save_web(&core, &valid_new, now));

    // ReadOnly target also projects can_save == false.
    core.with(|s| {
        s.unlocked.as_mut().unwrap().drafts = Default::default();
        s.access.target.as_mut().unwrap().read_only = true;
    });
    let ro_view = conn.web_view(&core, now as i64).unwrap();
    assert!(!ro_view.can_save);
    assert!(!conn.can_save_web(&core, &valid_new, now));

    // Expired capture lifetime projects can_save == false.
    core.with(|s| {
        s.access.target.as_mut().unwrap().read_only = false;
    });
    clock.advance(60_000);
    assert!(conn.web_view(&core, (now + 1) as i64).is_none());
    assert!(!conn.can_save_web(&core, &valid_new, now + 1));
}
