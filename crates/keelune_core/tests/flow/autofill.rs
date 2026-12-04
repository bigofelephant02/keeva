use super::support::{FakePlatform, Fixture, PASSWORD, SENTINEL, drive, entries};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keelune_core::{
    AccessIntent, Effect, LocalIpcEvent, Outcome, Reply, Zeroizing,
    autofill::{EXTENSION_ORIGIN, MANIFEST_FILENAME},
    draft,
    workspace::Scope,
};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use snow::{Builder, TransportState};

/// The synthetic initiator uses only the public v1 messages and native session API.
struct Client {
    transport: TransportState,
    connection_id: String,
    now: u64,
}

fn packet(kind: &str, cipher: &[u8]) -> Vec<u8> {
    serde_json::to_vec(&json!({"kind":kind,"v":1,"body":URL_SAFE_NO_PAD.encode(cipher)})).unwrap()
}

fn body(packet: &[u8]) -> Vec<u8> {
    let parsed: Value = serde_json::from_slice(packet).unwrap();
    URL_SAFE_NO_PAD
        .decode(parsed["body"].as_str().unwrap())
        .unwrap()
}

const NOW: u64 = 59_000;
const DIRECTORY: &str = "/syn/chrome-hosts";

fn inbound(f: &Fixture, connection_id: &str, bytes: Vec<u8>, now: u64) -> Reply {
    f.core.autofill_local_event(
        LocalIpcEvent::Message {
            connection_id: connection_id.to_owned(),
            bytes: Zeroizing::new(bytes),
        },
        now,
    )
}

fn frame(platform: &mut FakePlatform, connection_id: &str) -> Zeroizing<Vec<u8>> {
    assert!(
        !platform.sent_frames.is_empty(),
        "expected an outbound frame"
    );
    let (recipient, bytes) = platform.sent_frames.remove(0);
    assert!(recipient == connection_id);
    bytes
}

impl Client {
    fn pair(f: &mut Fixture) -> Self {
        f.platform.add_directory(DIRECTORY);
        f.platform.next_directory = Some(DIRECTORY.into());
        f.platform
            .bundle_executables
            .insert("KeeluneNativeMessagingHost".into());
        drive(
            &f.core,
            &mut f.platform,
            f.core.autofill_authorize_directory(),
            NOW,
        );
        drive(
            &f.core,
            &mut f.platform,
            f.core.autofill_set_enabled(true),
            NOW,
        );
        let view = f.core.autofill_view();
        assert!(
            view.authorized && view.enabled && view.listening && !view.busy && view.issue.is_none()
        );
        assert!(
            f.platform
                .file_bytes(&format!("{DIRECTORY}/{MANIFEST_FILENAME}"))
                .is_some()
        );
        let connection_id = f.platform.connect("ipc.sock").unwrap();
        let reply = f.core.autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id: connection_id.clone(),
                peer: "synthetic-bridge".into(),
            },
            NOW,
        );
        drive(&f.core, &mut f.platform, reply, NOW);
        let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
        let mut hs = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap())
            .local_private_key(&[0x33; 32])
            .unwrap()
            .prologue(prologue.as_bytes())
            .unwrap()
            .build_initiator()
            .unwrap();
        let mut buf = [0; 256];
        let n = hs.write_message(&15u32.to_be_bytes(), &mut buf).unwrap();
        let reply = inbound(f, &connection_id, packet("handshake", &buf[..n]), NOW);
        drive(&f.core, &mut f.platform, reply, NOW);
        hs.read_message(&body(&frame(&mut f.platform, &connection_id)), &mut buf)
            .unwrap();
        let n = hs.write_message(&[], &mut buf).unwrap();
        let reply = inbound(f, &connection_id, packet("handshake", &buf[..n]), NOW);
        drive(&f.core, &mut f.platform, reply, NOW);
        let hash = hs.get_handshake_hash().to_vec();
        let mut client = Self {
            transport: hs.into_transport_mode().unwrap(),
            connection_id,
            now: NOW,
        };
        let answer = client.exchange(f, json!({"type":"auth","pinned":false}));
        assert!(answer["type"] == "auth");
        let nonce = [7; 32];
        let digest = Sha256::new()
            .chain_update(b"Keelune/pair-commit/v1")
            .chain_update([1])
            .chain_update(&hash)
            .chain_update(nonce)
            .finalize();
        let answer = client.exchange(
            f,
            json!({"type":"pairCommit","digest":URL_SAFE_NO_PAD.encode(digest)}),
        );
        let commit = answer["digest"].as_str().unwrap();
        let answer = client.exchange(
            f,
            json!({"type":"pairReveal","nonce":URL_SAFE_NO_PAD.encode(nonce)}),
        );
        assert!(f.platform.window_visible);
        let server_nonce = URL_SAFE_NO_PAD
            .decode(answer["nonce"].as_str().unwrap())
            .unwrap();
        let expected = Sha256::new()
            .chain_update(b"Keelune/pair-commit/v1")
            .chain_update([2])
            .chain_update(&hash)
            .chain_update(&server_nonce)
            .finalize();
        assert!(commit == URL_SAFE_NO_PAD.encode(expected));
        let code = Sha256::new()
            .chain_update(b"Keelune/pair-sas/v1")
            .chain_update(hash)
            .chain_update(nonce)
            .chain_update(server_nonce)
            .finalize();
        let prompt = f.core.autofill_view().pairing.unwrap();
        assert!(
            prompt.code
                == format!(
                    "{:06}",
                    u32::from_be_bytes(code[..4].try_into().unwrap()) % 1_000_000
                )
        );
        let reply = f.core.autofill_decide_pairing(&prompt.pairing_id, true);
        drive(&f.core, &mut f.platform, reply, NOW);
        assert!(client.read(&mut f.platform)["type"] == "paired");
        let ready = client.exchange(f, json!({"type":"pairAck"}));
        assert!(ready["type"] == "ready");
        assert!(client.read(&mut f.platform)["appearanceMode"] == "system");
        assert!(f.core.autofill_view().pairing.is_none());
        assert_eq!(f.core.autofill_view().client_ids.len(), 1);
        client
    }

    fn send(&mut self, f: &Fixture, payload: Value) -> Reply {
        let plain = Zeroizing::new(serde_json::to_vec(&payload).unwrap());
        let mut cipher = vec![0; plain.len() + 16];
        self.transport.write_message(&plain, &mut cipher).unwrap();
        inbound(
            f,
            &self.connection_id,
            packet("transport", &cipher),
            self.now,
        )
    }

    fn read(&mut self, platform: &mut FakePlatform) -> Value {
        let packet = frame(platform, &self.connection_id);
        let cipher = body(&packet);
        let mut plain = Zeroizing::new(vec![0; cipher.len()]);
        let n = self.transport.read_message(&cipher, &mut plain).unwrap();
        serde_json::from_slice(&plain[..n]).unwrap()
    }

    fn exchange(&mut self, f: &mut Fixture, payload: Value) -> Value {
        let reply = self.send(f, payload);
        drive(&f.core, &mut f.platform, reply, self.now);
        self.read(&mut f.platform)
    }
}

fn request(kind: &str, seq: u8, field_set: &str, intent: &str) -> Value {
    json!({"type":kind, "requestId":URL_SAFE_NO_PAD.encode([seq;16]),"fieldSet":field_set,"intent":intent,
        "context":{"tabId":7,"frameId":0,"documentId":"synthetic","topDocumentId":"synthetic","topOrigin":"https://example.com","frameOrigin":"https://example.com"}})
}

#[test]
fn authenticated_autofill_reads_committed_fields_and_expires_with_the_vault() {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic");
        entry.set_unprotected(fields::URL, "https://example.com/login");
        entry.set_unprotected(fields::USERNAME, "synthetic-user");
        entry.set_protected(fields::PASSWORD, SENTINEL);
        entry.set_protected(
            "otp",
            "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8",
        );
    }
    let mut bytes = vec![];
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file("/syn/autofill.kdbx", &bytes, true);
    let id = f.open("/syn/autofill.kdbx");
    let mut client = Client::pair(&mut f);
    let query = request("query", 1, "password", "fill");
    assert!(client.exchange(&mut f, query.clone())["type"] == "locked");
    let unlock = json!({"type":"unlock","requestId":query["requestId"],"context":query["context"]});
    f.platform.window_visible = false;
    let reply = client.send(&f, unlock);
    drive(&f.core, &mut f.platform, reply, client.now);
    assert!(f.platform.window_visible);
    assert!(f.platform.sent_frames.is_empty());
    let unlock = f.core.submit_access(AccessIntent::UnlockWithPassword {
        id,
        secret: Zeroizing::new(PASSWORD.to_owned()),
    });
    drive(&f.core, &mut f.platform, unlock, client.now);
    let candidates = client.read(&mut f.platform);
    assert!(candidates["type"] == "candidates");
    let session = f.core.workspace_start(3).unwrap().session;
    let id = entries(&f.core, &session, &Scope::All)
        .unwrap()
        .remove(0)
        .id;
    let draft = f
        .core
        .begin_draft(&session, draft::Target::Existing(id))
        .unwrap();
    f.core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::PASSWORD.into(),
                value: Zeroizing::new("synthetic-draft".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let mut release = request("release", 1, "password", "fill");
    release["entryToken"] = candidates["items"][0]["entryToken"].clone();
    let answer = client.exchange(&mut f, release.clone());
    assert!(answer["fields"] == json!({"password":SENTINEL}));
    assert!(client.exchange(&mut f, release)["type"] == "error");

    let totp = client.exchange(&mut f, request("query", 2, "totp", "copyTotp"));
    let mut release = request("release", 2, "totp", "copyTotp");
    release["entryToken"] = totp["items"][0]["entryToken"].clone();
    let reply = client.send(&f, release);
    assert!(
        !reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::LocalIpcSend { .. }))
    );
    assert!(reply.effects.iter().any(|e| matches!(
        e,
        Effect::ClipboardWrite {
            concealed: true,
            ..
        }
    )));
    drive(&f.core, &mut f.platform, reply, client.now);
    let answer = client.read(&mut f.platform);
    assert!(answer == json!({"type":"copied","requestId":URL_SAFE_NO_PAD.encode([2;16])}));
    assert!(
        f.platform.clipboard() == Some(("94287082", true)),
        "unexpected synthetic clipboard receipt"
    );
    client.now += 30_000;
    let wake = f.core.report(Outcome::Woke, client.now);
    drive(&f.core, &mut f.platform, wake, client.now);
    assert!(f.platform.clipboard_text().is_none());

    let candidates = client.exchange(&mut f, request("query", 3, "password", "fill"));
    let mut release = request("release", 3, "password", "fill");
    release["entryToken"] = candidates["items"][0]["entryToken"].clone();
    let lock = f.core.lock();
    // The browser has not received invalidation when the release arrives.
    let pending = client.send(&f, release);
    drive(&f.core, &mut f.platform, lock, client.now);
    drive(&f.core, &mut f.platform, pending, client.now);
    assert!(client.read(&mut f.platform)["type"] == "invalidate");
    assert!(client.read(&mut f.platform)["type"] == "error");

    let paired = f.core.autofill_view().client_ids;
    drive(
        &f.core,
        &mut f.platform,
        f.core.autofill_set_enabled(false),
        client.now,
    );
    assert!(!f.core.autofill_view().listening);
    assert!(
        f.platform
            .file_bytes(&format!("{DIRECTORY}/{MANIFEST_FILENAME}"))
            .is_none()
    );
    drive(
        &f.core,
        &mut f.platform,
        f.core.autofill_set_enabled(true),
        client.now,
    );
    assert!(f.core.autofill_view().client_ids == paired);
}

#[test]
fn query_at_idle_deadline_keeps_its_unlock_request_in_the_new_session() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    let mut client = Client::pair(&mut f);
    let unlock = f.core.submit_access(AccessIntent::UnlockWithPassword {
        id: id.clone(),
        secret: Zeroizing::new(PASSWORD.to_owned()),
    });
    let (_, deadline) = drive(&f.core, &mut f.platform, unlock, client.now);
    client.now = deadline.expect("unlocked vault schedules an idle deadline");
    assert!(client.now > NOW);
    let query = request("query", 1, "password", "fill");
    let reply = client.send(&f, query.clone());
    let (events, _) = drive(&f.core, &mut f.platform, reply, client.now);
    assert!(events.contains(&keelune_core::Event::Locked(keelune_core::LockReason::Idle)));
    assert!(client.read(&mut f.platform)["type"] == "invalidate");
    let locked = client.read(&mut f.platform);
    assert!(locked["type"] == "locked" && locked["requestId"] == query["requestId"]);

    f.platform.window_visible = false;
    let unlock_request =
        json!({"type":"unlock", "requestId":query["requestId"], "context":query["context"]});
    let reply = client.send(&f, unlock_request);
    drive(&f.core, &mut f.platform, reply, client.now);
    assert!(f.platform.window_visible);
    assert!(f.platform.sent_frames.is_empty());
    let unlock = f.core.submit_access(AccessIntent::UnlockWithPassword {
        id,
        secret: Zeroizing::new(PASSWORD.to_owned()),
    });
    drive(&f.core, &mut f.platform, unlock, client.now);
    let response = client.read(&mut f.platform);
    assert!(response["type"] == "candidates" && response["requestId"] == query["requestId"]);
}
