use super::Runtime;
use crate::autofill::{EXTENSION_ORIGIN, Identity, PairingPrompt};
use crate::{Core, CoreConfig, Effect, KeychainError, Outcome, Reply, Token, Zeroizing};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keelune_platform::LocalIpcEvent;
use serde_json::{Value, json};
use snow::{Builder, HandshakeState, TransportState};
use std::sync::{
    Arc,
    atomic::{AtomicU64, Ordering},
};

#[derive(Default)]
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

const CONNECTION: &str = "synthetic-helper-1";

#[derive(Default)]
struct Host {
    runtime: Runtime,
    core: Core,
    reply: Reply,
    now: u64,
}

impl Host {
    fn activate(&mut self) -> Token {
        self.runtime
            .set_active(&self.core, true, self.now, &mut self.reply);
        let Effect::KeychainGet { token, .. } = self.take_effect("keychainGet") else {
            unreachable!()
        };
        token
    }

    fn read(&mut self, token: Token, result: Result<Zeroizing<Vec<u8>>, KeychainError>) {
        assert!(self.runtime.report_keychain(
            &self.core,
            &Outcome::KeychainRead { token, result },
            self.now,
            &mut self.reply
        ));
    }

    fn load(record: Zeroizing<Vec<u8>>) -> Self {
        let mut host = Self::default();
        let token = host.activate();
        host.read(token, Ok(record));
        host
    }

    fn with_clock(clock: Arc<dyn crate::Clock>) -> Self {
        Self {
            runtime: Runtime::default(),
            core: Core::with_config_and_clock(CoreConfig::default(), clock),
            reply: Reply::default(),
            now: 0,
        }
    }

    fn load_with_clock(record: Zeroizing<Vec<u8>>, clock: Arc<dyn crate::Clock>) -> Self {
        let mut host = Self::with_clock(clock);
        let token = host.activate();
        host.read(token, Ok(record));
        host
    }

    fn take_effect(&mut self, name: &str) -> Effect {
        let index = self
            .reply
            .effects
            .iter()
            .position(|e| e.capability_name() == Some(name))
            .unwrap_or_else(|| panic!("missing {name}"));
        self.reply.effects.remove(index)
    }

    fn has(&self, name: &str) -> bool {
        self.reply
            .effects
            .iter()
            .any(|e| e.capability_name() == Some(name))
    }

    fn ipc(&mut self, event: LocalIpcEvent) {
        let _ = self
            .runtime
            .ipc(&self.core, event, self.now, &mut self.reply);
    }

    fn connect(&mut self, id: &str) {
        self.ipc(LocalIpcEvent::Connected {
            connection_id: id.into(),
            peer: "synthetic-verified-helper".into(),
        });
    }

    fn packet(&mut self, id: &str, kind: &str, cipher: &[u8]) {
        let bytes =
            serde_json::to_vec(&json!({"v":1,"kind":kind,"body":URL_SAFE_NO_PAD.encode(cipher)}))
                .unwrap();
        self.ipc(LocalIpcEvent::Message {
            connection_id: id.into(),
            bytes: Zeroizing::new(bytes),
        });
    }

    fn next_send(&mut self, id: &str) -> (Token, Vec<u8>) {
        let Effect::LocalIpcSend {
            token,
            connection_id,
            bytes,
        } = self.take_effect("localIpcSend")
        else {
            unreachable!()
        };
        assert_eq!(connection_id, id);
        let envelope: Value = serde_json::from_slice(&bytes).unwrap();
        let cipher = URL_SAFE_NO_PAD
            .decode(envelope["body"].as_str().unwrap())
            .unwrap();
        (token, cipher)
    }

    fn deliver(&mut self, id: &str) -> Vec<u8> {
        let (token, cipher) = self.next_send(id);
        assert!(!self.has("localIpcSend"));
        assert_eq!(
            self.runtime.claim_send(&self.core, token, self.now),
            Some(true)
        );
        assert_eq!(
            self.runtime.claim_send(&self.core, token, self.now),
            Some(false)
        );
        self.runtime
            .report_sent(&self.core, token, true, self.now, &mut self.reply);
        cipher
    }

    fn pending_write(&mut self) -> (Token, Zeroizing<Vec<u8>>) {
        let Effect::KeychainPut { token, bytes, .. } = self.take_effect("keychainPut") else {
            unreachable!()
        };
        assert_eq!(self.runtime.claim_write(token, self.now), Some(true));
        assert_ne!(self.runtime.claim_write(token, self.now), Some(true));
        (token, bytes)
    }

    fn stored(&mut self, token: Token, result: Result<(), KeychainError>) {
        assert!(self.runtime.report_keychain(
            &self.core,
            &Outcome::KeychainStored { token, result },
            self.now,
            &mut self.reply
        ));
    }

    fn decide(&mut self, prompt: &PairingPrompt, approve: bool) {
        self.runtime.decide(
            &self.core,
            &prompt.pairing_id,
            approve,
            self.now,
            &mut self.reply,
        );
    }

    fn revoke(&mut self, client: &str) {
        self.runtime
            .revoke(&self.core, client, self.now, &mut self.reply);
    }
}

/// Independent initiator for the published wire format. Only platform events and
/// receipts enter the runtime. No test accesses its identity or connection map.
struct Client<'a> {
    id: &'a str,
    host_key: Vec<u8>,
    transport: TransportState,
}

impl<'a> Client<'a> {
    fn start(host: &mut Host, id: &str, private: u8) -> HandshakeState {
        host.connect(id);
        let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
        let mut hs = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap())
            .local_private_key(&[private; 32])
            .unwrap()
            .prologue(prologue.as_bytes())
            .unwrap()
            .build_initiator()
            .unwrap();
        let mut buf = [0; 256];
        let size = hs.write_message(&15u32.to_be_bytes(), &mut buf).unwrap();
        host.packet(id, "handshake", &buf[..size]);
        hs
    }

    fn finish(host: &mut Host, id: &'a str, mut hs: HandshakeState) -> Self {
        let mut buf = [0; 256];
        hs.read_message(&host.deliver(id), &mut buf).unwrap();
        let size = hs.write_message(&[], &mut buf).unwrap();
        host.packet(id, "handshake", &buf[..size]);
        Self {
            id,
            host_key: hs.get_remote_static().unwrap().to_vec(),
            transport: hs.into_transport_mode().unwrap(),
        }
    }

    fn connect(host: &mut Host, id: &'a str, private: u8) -> Self {
        let hs = Self::start(host, id, private);
        Self::finish(host, id, hs)
    }

    fn send(&mut self, host: &mut Host, msg: Value) {
        let plain = serde_json::to_vec(&msg).unwrap();
        let mut cipher = vec![0; plain.len() + 16];
        self.transport.write_message(&plain, &mut cipher).unwrap();
        host.packet(self.id, "transport", &cipher);
    }

    fn receive(&mut self, host: &mut Host) -> Value {
        let cipher = host.deliver(self.id);
        let mut plain = Zeroizing::new(vec![0; cipher.len()]);
        let n = self.transport.read_message(&cipher, &mut plain).unwrap();
        serde_json::from_slice(&plain[..n]).unwrap()
    }

    fn prompt(&mut self, host: &mut Host) -> PairingPrompt {
        self.send(host, json!({"type":"auth","pinned":false}));
        assert_eq!(self.receive(host), json!({"type":"auth","pinned":false}));
        self.send(host, json!({"type":"pairRequest"}));
        host.runtime.prompt().expect("pending local confirmation")
    }

    fn approve(&mut self, host: &mut Host) -> (Token, Zeroizing<Vec<u8>>) {
        let prompt = self.prompt(host);
        host.decide(&prompt, true);
        assert_eq!(self.receive(host)["type"], "paired");
        assert!(!host.has("keychainPut"));
        self.send(host, json!({"type":"pairAck"}));
        assert!(!host.has("localIpcSend"));
        host.pending_write()
    }
}

#[test]
fn first_handshake_waits_for_read_and_claimed_creation_receipt() {
    let mut host = Host::default();
    let token = host.activate();
    let hs = Client::start(&mut host, CONNECTION, 5);
    assert!(!host.has("localIpcClose") && !host.has("localIpcSend"));
    host.read(token, Err(KeychainError::NotFound));
    let (write, record) = host.pending_write();
    assert!(
        Identity::decode(&record)
            .unwrap()
            .paired_clients()
            .is_empty()
    );
    assert!(!host.has("localIpcSend"));
    host.stored(write, Ok(()));
    let mut client = Client::finish(&mut host, CONNECTION, hs);
    client.prompt(&mut host);
}

#[test]
fn paired_identity_survives_restart_and_revocation_survives_another_restart() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut client = Client::connect(&mut host, CONNECTION, 5);
    let (write, saved) = client.approve(&mut host);
    assert!(host.runtime.clients().is_empty());
    host.stored(write, Ok(()));
    assert_eq!(client.receive(&mut host)["type"], "ready");
    assert_eq!(client.receive(&mut host)["type"], "appearance");
    let clients = host.runtime.clients();
    assert_eq!(clients.len(), 1);

    let mut restored = Host::load(saved);
    assert_eq!(restored.runtime.clients(), clients);
    let mut known = Client::connect(&mut restored, CONNECTION, 5);
    assert!(known.host_key == client.host_key);
    known.send(&mut restored, json!({"type":"auth","pinned":true}));
    assert_eq!(
        known.receive(&mut restored),
        json!({"type":"auth","pinned":true})
    );
    assert_eq!(known.receive(&mut restored)["type"], "ready");
    let (unsent, _) = restored.next_send(CONNECTION);
    restored.revoke(&clients[0]);
    let (write, revoked) = restored.pending_write();
    restored.revoke(&clients[0]);
    assert!(!restored.has("keychainPut"));
    restored.stored(write, Ok(()));
    assert_ne!(
        restored
            .runtime
            .claim_send(&restored.core, unsent, restored.now),
        Some(true)
    );
    assert!(restored.has("localIpcClose"));
    assert!(restored.runtime.clients().is_empty());

    let mut final_host = Host::load(revoked);
    let mut rejected = Client::connect(&mut final_host, CONNECTION, 5);
    assert!(rejected.host_key == known.host_key);
    rejected.send(&mut final_host, json!({"type":"auth","pinned":true}));
    assert_eq!(
        rejected.receive(&mut final_host),
        json!({"type":"auth","pinned":false})
    );
    assert!(!final_host.has("localIpcSend"));
}

#[test]
fn rejection_and_timeout_discard_the_prompt_without_enrollment() {
    for reject in [true, false] {
        let mut host = Host::load(Identity::generate().unwrap().encode());
        let mut client = Client::connect(&mut host, CONNECTION, 6);
        let prompt = client.prompt(&mut host);
        if reject {
            host.decide(&prompt, false);
        } else {
            host.now = 120_000;
            host.runtime.wake(&host.core, host.now, &mut host.reply);
        }
        assert!(host.has("localIpcClose"));
        assert!(host.runtime.prompt().is_none());
        host.decide(&prompt, true);
        assert!(!host.has("keychainPut") && !host.has("localIpcSend"));
        assert!(host.runtime.clients().is_empty());
    }
}

#[test]
fn disconnected_prompt_cannot_approve_a_reused_connection_id() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut first = Client::connect(&mut host, CONNECTION, 7);
    let stale = first.prompt(&mut host);
    host.ipc(LocalIpcEvent::Disconnected {
        connection_id: CONNECTION.into(),
    });
    let mut second = Client::connect(&mut host, CONNECTION, 7);
    let current = second.prompt(&mut host);
    assert!(current.pairing_id != stale.pairing_id);
    host.decide(&stale, true);
    assert!(host.runtime.prompt() == Some(current.clone()));
    assert!(!host.has("localIpcSend") && !host.has("keychainPut"));
    host.decide(&current, true);
    assert_eq!(second.receive(&mut host)["type"], "paired");
    host.decide(&current, true);
    assert!(!host.has("localIpcSend") && !host.has("keychainPut"));
    host.ipc(LocalIpcEvent::Disconnected {
        connection_id: CONNECTION.into(),
    });
    assert!(host.runtime.clients().is_empty());
}

#[test]
fn expired_enrollment_cannot_claim_a_pending_identity_write() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut client = Client::connect(&mut host, CONNECTION, 7);
    let prompt = client.prompt(&mut host);
    host.decide(&prompt, true);
    assert_eq!(client.receive(&mut host)["type"], "paired");
    client.send(&mut host, json!({"type":"pairAck"}));
    let Effect::KeychainPut { token, .. } = host.take_effect("keychainPut") else {
        unreachable!()
    };
    host.now += super::ENROLLMENT_MS;
    assert_ne!(host.runtime.claim_write(token, host.now), Some(true));
    assert!(host.runtime.clients().is_empty());
}

#[test]
fn failed_enrollment_receipt_never_grants_the_client_access() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut client = Client::connect(&mut host, CONNECTION, 7);
    let (write, _) = client.approve(&mut host);
    host.stored(write, Err(KeychainError::Unavailable));
    assert!(host.runtime.issue().is_some());
    assert!(host.runtime.clients().is_empty());
    assert!(host.has("localIpcClose"));
    assert!(!host.has("localIpcSend"));
}

#[path = "../../../tests/support/fake.rs"]
mod fake;

fn drive(core: &Core, platform: &mut fake::FakePlatform, reply: Reply, now: u64) {
    let mut effects = std::collections::VecDeque::from(reply.effects);
    while let Some(effect) = effects.pop_front() {
        if let Some(outcome) = keelune_platform::execute_effect(platform, effect).0 {
            effects.extend(core.report(outcome, now).effects);
        }
    }
}

fn request(kind: &str, id: u8, field: &str, intent: &str) -> Value {
    json!({"type":kind, "requestId":URL_SAFE_NO_PAD.encode([id;16]), "fieldSet":field, "intent":intent,
        "context":{"tabId":7,"frameId":0,"documentId":"doc","topDocumentId":"doc",
        "topOrigin":"https://example.com","frameOrigin":"https://example.com"}})
}

#[test]
fn unlock_resumes_query_copy_waits_for_receipt_and_lock_cancels_pending_release() {
    use crate::AccessIntent;
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::URL, "https://example.com/login");
        entry.set_protected(fields::PASSWORD, "synthetic-entry-secret");
        entry.set_protected(
            crate::autofill::OTP_FIELD,
            "otpauth://totp/Test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );
    }
    let mut bytes = vec![];
    let password = "synthetic-vault-secret";
    db.save(&mut bytes, DatabaseKey::new().with_password(password))
        .unwrap();
    let mut platform = fake::FakePlatform::default();
    platform.add_file("/syn/runtime.kdbx", &bytes, true);
    platform.next_open = Some("/syn/runtime.kdbx".into());
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let dir = tempfile::tempdir().unwrap();
    drive(
        &host.core,
        &mut platform,
        host.core.start(dir.path().into()),
        host.now,
    );
    drive(
        &host.core,
        &mut platform,
        host.core.submit_access_at(AccessIntent::OpenFile, 0),
        host.now,
    );
    let target = host.core.access_view().target.unwrap();
    let mut client = Client::connect(&mut host, CONNECTION, 8);
    let (write, _) = client.approve(&mut host);
    host.stored(write, Ok(()));
    assert_eq!(client.receive(&mut host)["type"], "ready");
    assert_eq!(client.receive(&mut host)["type"], "appearance");
    host.take_effect("activateWindow"); // Pairing already activated the window.
    host.runtime
        .appearance_changed(&host.core, host.now, &mut host.reply);
    assert!(!host.has("localIpcSend"));
    assert!(host.core.set_color_style(crate::ColorStyle::Violet));
    host.runtime
        .appearance_changed(&host.core, host.now, &mut host.reply);
    assert_eq!(client.receive(&mut host)["colorStyle"], "violet");
    host.runtime
        .appearance_changed(&host.core, host.now, &mut host.reply);
    assert!(!host.has("localIpcSend"));

    let query = request("query", 1, "totp", "copyTotp");
    client.send(&mut host, query.clone());
    assert_eq!(client.receive(&mut host)["type"], "locked");
    client.send(
        &mut host,
        json!({"type":"unlock","requestId":query["requestId"],"context":query["context"]}),
    );
    assert!(host.has("activateWindow"));
    drive(
        &host.core,
        &mut platform,
        host.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: target.id,
                secret: Zeroizing::new(password.into()),
            },
            0,
        ),
        host.now,
    );
    host.runtime.resume(&host.core, host.now, &mut host.reply);
    let candidates = client.receive(&mut host);
    assert_eq!(candidates["type"], "candidates");
    let mut copy = request("release", 1, "totp", "copyTotp");
    copy["entryToken"] = candidates["items"][0]["entryToken"].clone();
    client.send(&mut host, copy);
    assert!(!host.has("localIpcSend"));
    let effect = host.take_effect("clipboardWrite");
    let Effect::ClipboardWrite {
        token,
        concealed: true,
        ..
    } = effect
    else {
        panic!("concealed copy required")
    };
    assert_eq!(
        host.runtime.claim_copy(&host.core, token, host.now),
        Some(true)
    );
    assert_eq!(
        host.runtime.claim_copy(&host.core, token, host.now),
        Some(false)
    );
    let outcome = keelune_platform::execute_effect(&mut platform, effect)
        .0
        .unwrap();
    drive(
        &host.core,
        &mut platform,
        host.core.report(outcome, host.now),
        host.now,
    );
    host.runtime
        .clipboard_reported(&host.core, token, host.now, &mut host.reply);
    assert_eq!(
        client.receive(&mut host),
        json!({"type":"copied","requestId":query["requestId"]})
    );

    client.send(&mut host, request("query", 3, "totp", "copyTotp"));
    let candidates = client.receive(&mut host);
    let mut copy = request("release", 3, "totp", "copyTotp");
    copy["entryToken"] = candidates["items"][0]["entryToken"].clone();
    client.send(&mut host, copy);
    let Effect::ClipboardWrite { token: expired, .. } = host.take_effect("clipboardWrite") else {
        unreachable!()
    };
    host.now += 60_000;
    assert_eq!(
        host.runtime.claim_copy(&host.core, expired, host.now),
        Some(false)
    );
    assert!(!host.core.claim_effect(expired));

    client.send(&mut host, request("query", 2, "password", "fill"));
    let candidates = client.receive(&mut host);
    assert_eq!(candidates["type"], "candidates");
    assert!(candidates["items"][0]["entryToken"].is_string());
    let mut release = request("release", 2, "password", "fill");
    release["entryToken"] = candidates["items"][0]["entryToken"].clone();
    client.send(&mut host, release);
    let (pending, _) = host.next_send(CONNECTION);
    drive(&host.core, &mut platform, host.core.lock(), host.now);
    assert_eq!(
        host.runtime.claim_send(&host.core, pending, host.now),
        Some(false)
    );
    host.runtime
        .invalidate(&host.core, host.now, &mut host.reply);
    assert!(host.has("localIpcClose"));
}

#[test]
fn two_confirmed_clients_cannot_write_competing_enrollments() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut first = Client::connect(&mut host, CONNECTION, 5);
    let (write, saved) = first.approve(&mut host);
    let mut second = Client::connect(&mut host, "synthetic-helper-2", 6);
    let prompt = second.prompt(&mut host);
    host.decide(&prompt, true);
    assert_eq!(second.receive(&mut host)["type"], "paired");
    second.send(&mut host, json!({"type":"pairAck"}));
    assert!(!host.has("keychainPut"));
    assert!(
        matches!(host.take_effect("localIpcClose"), Effect::LocalIpcClose { connection_id, .. } if connection_id == second.id)
    );
    assert!(host.runtime.clients().is_empty());
    host.stored(write, Ok(()));
    assert_eq!(first.receive(&mut host)["type"], "ready");
    assert_eq!(
        host.runtime.clients(),
        Identity::decode(&saved).unwrap().paired_clients()
    );
    assert_eq!(host.runtime.clients().len(), 1);
}

#[test]
fn failed_revocation_reloads_the_committed_identity_before_retrying() {
    let mut host = Host::load(Identity::generate().unwrap().encode());
    let mut client = Client::connect(&mut host, CONNECTION, 9);
    let (enrollment, committed) = client.approve(&mut host);
    host.stored(enrollment, Ok(()));
    assert_eq!(client.receive(&mut host)["type"], "ready");
    assert_eq!(client.receive(&mut host)["type"], "appearance");
    let clients = host.runtime.clients();
    host.revoke(&clients[0]);
    let (failed, _) = host.pending_write();
    host.stored(failed, Err(KeychainError::Unavailable));
    assert!(host.runtime.issue() == Some(crate::autofill::AutofillIssue::SecureStore));
    assert!(!host.runtime.busy());
    assert!(host.has("localIpcClose"));

    host.runtime.retry(&host.core, host.now, &mut host.reply);
    let Effect::KeychainGet { token, .. } = host.take_effect("keychainGet") else {
        unreachable!()
    };
    host.runtime.retry(&host.core, host.now, &mut host.reply);
    assert!(!host.has("keychainGet") && !host.has("keychainPut"));
    host.read(token, Ok(committed));
    let Effect::KeychainPut {
        token,
        bytes: revoked,
        ..
    } = host.take_effect("keychainPut")
    else {
        unreachable!()
    };
    // A late success for the first write, and an unclaimed success for the
    // retry, must both leave the in-flight replacement and committed view intact.
    assert!(!host.runtime.report_keychain(
        &host.core,
        &Outcome::KeychainStored {
            token: failed,
            result: Ok(())
        },
        host.now,
        &mut host.reply
    ));
    host.stored(token, Ok(()));
    assert!(host.runtime.busy());
    assert_eq!(host.runtime.clients(), clients);
    assert_eq!(host.runtime.claim_write(token, host.now), Some(true));
    host.stored(token, Ok(()));
    assert!(host.runtime.clients().is_empty());
    assert!(!host.runtime.busy() && host.runtime.issue().is_none());
    assert!(Host::load(revoked).runtime.clients().is_empty());
}

#[test]
fn denied_reads_and_damaged_records_close_waiting_connections_without_replacing_identity() {
    for result in [
        Err(KeychainError::Cancelled),
        Err(KeychainError::Unavailable),
        Ok(Zeroizing::new(b"synthetic damaged record".to_vec())),
    ] {
        let mut host = Host::default();
        let token = host.activate();
        Client::start(&mut host, CONNECTION, 10);
        host.read(token, result);
        assert!(host.runtime.issue() == Some(crate::autofill::AutofillIssue::SecureStore));
        assert!(!host.runtime.busy());
        assert!(host.has("localIpcClose"));
        assert!(!host.has("keychainPut") && !host.has("localIpcSend"));
    }
}

#[test]
fn monotonic_clock_expires_unpaired_link_and_pending_grants_without_wall_advance() {
    use crate::AccessIntent;
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

    // 1. Pre-identity pending link expires when monotonic clock reaches ENROLLMENT_MS.
    let clock = Arc::new(FakeClock::new(500));
    let mut pre_identity = Host::with_clock(clock.clone());
    pre_identity.now = 1_000;
    let read_token = pre_identity.activate();
    pre_identity.connect(CONNECTION);
    clock.advance(super::ENROLLMENT_MS);
    pre_identity.read(read_token, Ok(Identity::generate().unwrap().encode()));
    assert!(pre_identity.has("localIpcClose"));
    assert!(pre_identity.runtime.clients().is_empty());

    // 2. Pending enrollment KeychainPut claim rejects after monotonic ENROLLMENT_MS.
    let clock = Arc::new(FakeClock::new(1_000));
    let mut host = Host::load_with_clock(Identity::generate().unwrap().encode(), clock.clone());
    host.now = 5_000;
    let mut client = Client::connect(&mut host, CONNECTION, 7);
    let prompt = client.prompt(&mut host);
    host.decide(&prompt, true);
    assert_eq!(client.receive(&mut host)["type"], "paired");
    client.send(&mut host, json!({"type":"pairAck"}));
    let Effect::KeychainPut { token, .. } = host.take_effect("keychainPut") else {
        unreachable!()
    };
    clock.advance(super::ENROLLMENT_MS);
    assert_ne!(host.runtime.claim_write(token, host.now), Some(true));
    assert!(host.runtime.clients().is_empty());

    // 3. Copy grant expires on monotonic clock even when caller `now` stays fixed.
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::URL, "https://example.com/login");
        entry.set_protected(fields::PASSWORD, "synthetic-entry-secret");
        entry.set_protected(
            crate::autofill::OTP_FIELD,
            "otpauth://totp/Test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );
    }
    let mut bytes = vec![];
    let password = "synthetic-vault-secret";
    db.save(&mut bytes, DatabaseKey::new().with_password(password))
        .unwrap();
    let clock = Arc::new(FakeClock::new(2_000));
    let mut platform = fake::FakePlatform::default();
    platform.add_file("/syn/runtime-mono.kdbx", &bytes, true);
    platform.next_open = Some("/syn/runtime-mono.kdbx".into());
    let mut host = Host::load_with_clock(Identity::generate().unwrap().encode(), clock.clone());
    host.now = 10_000;
    let dir = tempfile::tempdir().unwrap();
    drive(
        &host.core,
        &mut platform,
        host.core.start(dir.path().into()),
        host.now,
    );
    drive(
        &host.core,
        &mut platform,
        host.core.submit_access_at(AccessIntent::OpenFile, 0),
        host.now,
    );
    let target = host.core.access_view().target.unwrap();
    drive(
        &host.core,
        &mut platform,
        host.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: target.id,
                secret: Zeroizing::new(password.into()),
            },
            0,
        ),
        host.now,
    );
    let mut client = Client::connect(&mut host, CONNECTION, 8);
    let (write, _) = client.approve(&mut host);
    host.stored(write, Ok(()));
    assert_eq!(client.receive(&mut host)["type"], "ready");
    assert_eq!(client.receive(&mut host)["type"], "appearance");
    client.send(&mut host, request("query", 1, "totp", "copyTotp"));
    let candidates = client.receive(&mut host);
    let mut copy = request("release", 1, "totp", "copyTotp");
    copy["entryToken"] = candidates["items"][0]["entryToken"].clone();
    client.send(&mut host, copy);
    let Effect::ClipboardWrite { token, .. } = host.take_effect("clipboardWrite") else {
        unreachable!()
    };
    clock.advance(60_000);
    assert_eq!(
        host.runtime.claim_copy(&host.core, token, host.now),
        Some(false)
    );
}
