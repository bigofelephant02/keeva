//! Web TOTP binding crosses public Core, encrypted IPC and atomic file capabilities.
use super::support::{FakePlatform, Fixture, PASSWORD, SENTINEL, drive, entries, run_effect};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use keeva_core::{
    AccessIntent, AccessPhase, Effect, Event, FileError, IdleTimeout, LocalIpcEvent, Outcome,
    Reply, WebTotpBindConfirm, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget,
    WebTotpMatchLevel, Zeroizing, autofill::EXTENSION_ORIGIN, draft, save, workspace::Scope,
};
use serde_json::{Value, json};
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
    let index = platform
        .sent_frames
        .iter()
        .position(|(recipient, _)| recipient == connection_id)
        .expect("expected an outbound frame for this connection");
    let (recipient, bytes) = platform.sent_frames.remove(index);
    assert!(recipient == connection_id);
    bytes
}

impl Client {
    fn pair(f: &mut Fixture) -> Self {
        Self::pair_as(f, 0x33)
    }

    fn pair_as(f: &mut Fixture, private: u8) -> Self {
        let previous_clients = f.core.autofill_view().client_ids.len();
        drive(
            &f.core,
            &mut f.platform,
            f.core.autofill_set_enabled(true),
            NOW,
        );
        let view = f.core.autofill_view();
        assert!(view.enabled && view.listening && !view.busy && view.issue.is_none());
        let connection_id = f.platform.connect("ipc.sock").unwrap();
        let reply = f.core.autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id: connection_id.clone(),
                peer: "synthetic-bridge".into(),
            },
            NOW,
        );
        drive(&f.core, &mut f.platform, reply, NOW);
        let prologue = format!("Keeva/Chrome/v1\n{EXTENSION_ORIGIN}");
        let mut hs = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap())
            .local_private_key(&[private; 32])
            .unwrap()
            .prologue(prologue.as_bytes())
            .unwrap()
            .build_initiator()
            .unwrap();
        let mut buf = [0; 256];
        let n = hs.write_message(&31u32.to_be_bytes(), &mut buf).unwrap();
        let reply = inbound(f, &connection_id, packet("handshake", &buf[..n]), NOW);
        drive(&f.core, &mut f.platform, reply, NOW);
        hs.read_message(&body(&frame(&mut f.platform, &connection_id)), &mut buf)
            .unwrap();
        let n = hs.write_message(&[], &mut buf).unwrap();
        let reply = inbound(f, &connection_id, packet("handshake", &buf[..n]), NOW);
        drive(&f.core, &mut f.platform, reply, NOW);
        let mut client = Self {
            transport: hs.into_transport_mode().unwrap(),
            connection_id,
            now: NOW,
        };
        let answer = client.exchange(f, json!({"type":"auth","pinned":false}));
        assert!(answer["type"] == "auth");
        f.platform.set_window_visible(false);
        let reply = client.send(f, json!({"type":"pairRequest"}));
        drive(&f.core, &mut f.platform, reply, NOW);
        assert!(f.platform.window_visible());
        assert!(f.platform.sent_frames.is_empty());
        let prompt = f.core.autofill_view().pairing.unwrap();
        let reply = f.core.autofill_decide_pairing(&prompt.pairing_id, true);
        drive(&f.core, &mut f.platform, reply, NOW);
        assert!(client.read(&mut f.platform)["type"] == "paired");
        assert_eq!(f.core.autofill_view().client_ids.len(), previous_clients);
        let ack = client.send(f, json!({"type":"pairAck"}));
        assert!(
            ack.effects
                .iter()
                .any(|effect| matches!(effect, Effect::KeychainPut { .. }))
        );
        assert!(
            !ack.effects
                .iter()
                .any(|effect| matches!(effect, Effect::LocalIpcSend { .. }))
        );
        drive(&f.core, &mut f.platform, ack, NOW);
        let ready = client.read(&mut f.platform);
        assert!(ready["type"] == "ready");
        assert!(client.read(&mut f.platform)["appearanceMode"] == "system");
        assert!(f.core.autofill_view().pairing.is_none());
        assert_eq!(
            f.core.autofill_view().client_ids.len(),
            previous_clients + 1
        );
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

use image::{DynamicImage, GrayImage, ImageFormat, Luma};
use qrcode::{Color, QrCode};
use std::{collections::VecDeque, io::Cursor};

const VAULT: &str = "/syn/web-totp.kdbx";
const URI: &str = "otpauth://totp/Synthetic:account?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Synthetic&digits=8&period=30";

fn fixture() -> (Fixture, String, String) {
    fixture_for(false, true, "https://example.com/login")
}

fn fixture_for(existing_totp: bool, writable: bool, url: &str) -> (Fixture, String, String) {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic login");
        entry.set_unprotected(fields::URL, url);
        entry.set_unprotected(fields::USERNAME, "synthetic-user");
        entry.set_protected(fields::PASSWORD, SENTINEL);
        entry.set_unprotected(fields::NOTES, "Synthetic preserved notes");
        if existing_totp {
            entry.set_protected(
                "otp",
                "otpauth://totp/Old:account?secret=JBSWY3DPEHPK3PXP&issuer=Old",
            );
        }
    }
    let mut encrypted = Zeroizing::new(Vec::new());
    db.save(&mut *encrypted, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file(VAULT, &encrypted, writable);
    let id = f.open(VAULT);
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    let entry = entries(&f.core, &session, &Scope::All)
        .unwrap()
        .remove(0)
        .id;
    (f, session, entry)
}

fn context() -> Value {
    json!({"tabId":7,"frameId":0,"documentId":"synthetic",
        "topDocumentId":"synthetic","topOrigin":"https://example.com",
        "frameOrigin":"https://example.com"})
}

fn request_id(sequence: u8) -> String {
    URL_SAFE_NO_PAD.encode([sequence; 16])
}

fn qr_png(value: &str) -> Zeroizing<Vec<u8>> {
    // This independent QR encoder does not use the product decoder.
    let qr = QrCode::new(value.as_bytes()).expect("synthetic QR fixture");
    let scale = 6;
    let quiet = 4;
    let edge = (qr.width() + quiet * 2) * scale;
    let image = GrayImage::from_fn(edge as u32, edge as u32, |x, y| {
        let x = x as usize / scale;
        let y = y as usize / scale;
        let dark = x >= quiet
            && y >= quiet
            && x < qr.width() + quiet
            && y < qr.width() + quiet
            && qr[(x - quiet, y - quiet)] == Color::Dark;
        Luma([if dark { 0 } else { 255 }])
    });
    let mut output = Cursor::new(Vec::new());
    DynamicImage::ImageLuma8(image)
        .write_to(&mut output, ImageFormat::Png)
        .unwrap();
    Zeroizing::new(output.into_inner())
}

fn upload(f: &mut Fixture, client: &mut Client, sequence: u8) -> String {
    let image = qr_png(URI);
    let request_id = request_id(sequence);
    let ack = client.exchange(f, declaration(sequence, image.len()));
    assert!(
        ack["type"] == "webTotpAck" && ack["nextIndex"] == 0,
        "C-19 valid declaration starts the bounded upload"
    );
    finish_upload(f, client, &request_id, &image)
}

fn declaration(sequence: u8, bytes: usize) -> Value {
    json!({"type":"webTotpBegin", "requestId":request_id(sequence), "context":context(),
        "pageUrl":"https://example.com/security/totp", "totalBytes":bytes,
        "chunkCount":1,"mime":"image/png"})
}

fn finish_upload(f: &mut Fixture, client: &mut Client, request_id: &str, image: &[u8]) -> String {
    f.platform.set_window_visible(false);
    let reply = client.send(
        f,
        json!({"type":"webTotpChunk", "requestId":request_id,
        "index":0,"data":URL_SAFE_NO_PAD.encode(image)}),
    );
    assert!(
        reply
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::ActivateWindow)),
        "C-19 decoded upload requests the native bind window"
    );
    drive(&f.core, &mut f.platform, reply, client.now);
    let pending = client.read(&mut f.platform);
    assert!(
        pending["type"] == "webTotpPending" && pending["requestId"] == request_id,
        "C-19 image completion publishes only a pending bind"
    );
    assert!(
        f.platform.window_visible(),
        "C-19 atomic window activation is driven"
    );
    let view = f
        .core
        .web_totp_bind_view(client.now as i64)
        .expect("C-19 upload exposes a public bind preview");
    assert!(
        view.request_id == request_id,
        "C-19 bind preview keeps its request"
    );
    assert!(
        matches!(view.phase, WebTotpBindPhase::PendingConfirm),
        "C-19 bind waits for user confirmation"
    );
    assert!(
        view.current_code
            .as_ref()
            .is_some_and(|code| code.as_str() == "94287082"),
        "C-19 independent RFC 6238 counter-one vector"
    );
    view.bind_id
}

/// Pause only at public file capabilities, never inside the save implementation.
struct SaveDriver {
    effects: VecDeque<Effect>,
}

impl SaveDriver {
    fn new(reply: Reply) -> Self {
        Self {
            effects: reply.effects.into(),
        }
    }

    fn until_file_effect(&mut self, f: &mut Fixture, now: u64) -> Effect {
        while let Some(effect) = self.effects.pop_front() {
            if matches!(
                effect,
                Effect::ReadFile { .. } | Effect::AtomicReplace { .. }
            ) {
                return effect;
            }
            self.execute(f, effect, now);
        }
        panic!("C-19 verified save requires its next atomic file capability");
    }

    fn until_ipc_send(&mut self, f: &mut Fixture, now: u64) -> Effect {
        while let Some(effect) = self.effects.pop_front() {
            if matches!(effect, Effect::LocalIpcSend { .. }) {
                return effect;
            }
            self.execute(f, effect, now);
        }
        panic!("verified bind requires its next encrypted outbound send");
    }

    fn execute(&mut self, f: &mut Fixture, effect: Effect, now: u64) {
        if let Some(outcome) = run_effect(&f.core, &mut f.platform, effect).0 {
            self.effects.extend(f.core.report(outcome, now).effects);
        }
    }

    fn finish(mut self, f: &mut Fixture, now: u64) {
        while let Some(effect) = self.effects.pop_front() {
            self.execute(f, effect, now);
        }
    }
}

#[test]
fn c_19_existing_bind_releases_only_after_authenticated_save() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let bind_id = upload(&mut f, &mut client, 19);
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "C-19 image upload must not write the database"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &entry, NOW as i64)
            .unwrap()
            .is_none(),
        "C-19 preview must not change committed TOTP"
    );
    let reply = f.core.confirm_web_totp_bind(WebTotpBindConfirm {
        bind_id: bind_id.clone(),
        target: WebTotpBindTarget::Existing {
            entry: entry.clone(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: false,
    });
    let mut save = SaveDriver::new(reply);
    let read = save.until_file_effect(&mut f, client.now);
    assert!(
        matches!(read, Effect::ReadFile { .. }),
        "C-19 save authenticates its original source"
    );
    assert!(
        f.platform.sent_frames.is_empty(),
        "C-19 confirmation must not release before source authentication"
    );
    save.execute(&mut f, read, client.now);
    let replace = save.until_file_effect(&mut f, client.now);
    assert!(
        matches!(replace, Effect::AtomicReplace { .. }),
        "C-19 bind uses the standard atomic save"
    );
    assert!(
        f.platform.sent_frames.is_empty(),
        "C-19 candidate must not release before replacement"
    );
    save.execute(&mut f, replace, client.now);
    let readback = save.until_file_effect(&mut f, client.now);
    assert!(
        matches!(readback, Effect::ReadFile { .. }),
        "C-19 save authenticates its published bytes"
    );
    assert!(
        f.platform.sent_frames.is_empty(),
        "C-19 replacement receipt must not release before readback"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &entry, NOW as i64)
            .unwrap()
            .is_none(),
        "C-19 unverified publication must not update the unlocked snapshot"
    );
    save.execute(&mut f, readback, client.now);
    save.finish(&mut f, client.now);
    let invalidate = client.read(&mut f.platform);
    assert!(
        invalidate["type"] == "invalidate" && invalidate["preserveRequestId"] == request_id(19),
        "C-19 verified save invalidates old requests but preserves its bind request"
    );
    let released = client.read(&mut f.platform);
    assert!(
        released["type"] == "webTotpReleased" && released["requestId"] == request_id(19),
        "C-19 verified save releases only to the owning request"
    );
    assert!(
        released["fields"] == json!({"totp":"94287082"}),
        "C-19 release contains only the independent RFC TOTP vector"
    );
    let code = f
        .core
        .workspace_read_totp(&session, &entry, NOW as i64)
        .unwrap()
        .expect("C-19 verified TOTP is committed");
    assert!(
        code.code.as_str() == "94287082",
        "C-19 committed entry exposes the verified TOTP"
    );
    let detail = f.core.workspace_entry(&session, &entry).unwrap();
    assert!(
        detail
            .fields
            .iter()
            .any(|field| field.key == fields::PASSWORD && field.protected && field.value.is_none()),
        "C-19 bind preserves password protection"
    );
    assert!(
        f.core
            .workspace_reveal(&session, &entry, fields::PASSWORD, NOW as i64)
            .unwrap()
            .0
            .as_str()
            == SENTINEL,
        "C-19 bind preserves the committed password"
    );
    assert!(
        detail.fields.iter().any(|field| field.key == fields::NOTES
            && field.value.as_deref() == Some("Synthetic preserved notes")),
        "C-19 bind preserves unrelated fields"
    );
    let view = f
        .core
        .web_totp_bind_view(client.now as i64)
        .expect("C-19 completed bind remains visible until dismissed");
    assert!(
        matches!(view.phase, WebTotpBindPhase::Completed { filled: None, .. }),
        "C-19 committed bind waits for the browser fill receipt"
    );
    let receipt = client.send(
        &f,
        json!({"type":"webTotpFillResult",
        "requestId":request_id(19),"filled":true}),
    );
    drive(&f.core, &mut f.platform, receipt, client.now);
    let view = f
        .core
        .web_totp_bind_view(client.now as i64)
        .expect("C-19 browser receipt updates the public bind result");
    assert!(
        matches!(
            view.phase,
            WebTotpBindPhase::Completed {
                filled: Some(true),
                ..
            }
        ),
        "C-19 completed bind records the browser fill receipt"
    );
}

fn confirm(bind_id: &str, entry: &str, overwrite: bool, cross_site: bool) -> WebTotpBindConfirm {
    WebTotpBindConfirm {
        bind_id: bind_id.to_owned(),
        target: WebTotpBindTarget::Existing {
            entry: entry.to_owned(),
        },
        overwrite_confirmed: overwrite,
        cross_site_confirmed: cross_site,
    }
}

fn readback_pending(f: &mut Fixture, bind_id: &str, entry: &str, now: u64) -> (SaveDriver, Effect) {
    let mut save = SaveDriver::new(
        f.core
            .confirm_web_totp_bind(confirm(bind_id, entry, false, false)),
    );
    let read = save.until_file_effect(f, now);
    assert!(
        matches!(read, Effect::ReadFile { .. }),
        "save authenticates its original source"
    );
    save.execute(f, read, now);
    let replace = save.until_file_effect(f, now);
    assert!(
        matches!(replace, Effect::AtomicReplace { .. }),
        "save publishes atomically"
    );
    save.execute(f, replace, now);
    let readback = save.until_file_effect(f, now);
    assert!(
        matches!(readback, Effect::ReadFile { .. }),
        "save requires authenticated readback"
    );
    (save, readback)
}

fn assert_no_release(client: &mut Client, platform: &mut FakePlatform) {
    while platform
        .sent_frames
        .iter()
        .any(|(recipient, _)| recipient == &client.connection_id)
    {
        let response = client.read(platform);
        assert!(
            response["type"] != "webTotpReleased",
            "revoked bind must not release TOTP"
        );
    }
}

fn assert_bind_release(client: &mut Client, f: &mut Fixture, sequence: u8) {
    let invalidate = client.read(&mut f.platform);
    assert!(
        invalidate["type"] == "invalidate"
            && invalidate["preserveRequestId"] == request_id(sequence),
        "verified bind preserves only its own request"
    );
    let released = client.read(&mut f.platform);
    assert!(
        released["type"] == "webTotpReleased" && released["requestId"] == request_id(sequence),
        "verified bind releases only to its owning request"
    );
    assert!(
        released["fields"] == json!({"totp":"94287082"}),
        "bind releases only the independent RFC TOTP vector"
    );
}

#[test]
fn c_20_overwrite_and_cross_site_each_require_explicit_confirmation() {
    let (mut f, session, entry) = fixture_for(true, true, "https://other.invalid/login");
    let mut client = Client::pair(&mut f);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let bind_id = upload(&mut f, &mut client, 20);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    let target = view
        .entries
        .iter()
        .find(|candidate| candidate.entry == entry)
        .unwrap();
    assert!(
        target.requires_overwrite_confirm && target.requires_cross_site_confirm,
        "C-20 UI receives both independent confirmation requirements"
    );
    for (overwrite, cross_site) in [(false, false), (true, false), (false, true)] {
        let reply = f
            .core
            .confirm_web_totp_bind(confirm(&bind_id, &entry, overwrite, cross_site));
        assert!(
            !reply.effects.iter().any(|effect| matches!(
                effect,
                Effect::ReadFile { .. } | Effect::AtomicReplace { .. }
            )),
            "C-20 missing confirmation must not start a save"
        );
        drive(&f.core, &mut f.platform, reply, client.now);
        let denied = client.read(&mut f.platform);
        assert!(
            denied["type"] == "error" && denied["code"] == "denied",
            "C-20 missing confirmation is denied"
        );
        let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
        assert!(
            matches!(view.phase, WebTotpBindPhase::PendingConfirm),
            "C-20 missing confirmation keeps the preview"
        );
        assert!(
            f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
            "C-20 missing confirmation preserves the source"
        );
    }
    let reply = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, true, true));
    drive(&f.core, &mut f.platform, reply, client.now);
    assert_bind_release(&mut client, &mut f, 20);
    let code = f
        .core
        .workspace_read_totp(&session, &entry, NOW as i64)
        .unwrap()
        .unwrap();
    assert!(
        code.code.as_str() == "94287082",
        "C-20 explicit confirmation replaces the committed TOTP"
    );
    let detail = f.core.workspace_entry(&session, &entry).unwrap();
    assert!(
        detail.fields.iter().any(|field| field.key == fields::URL
            && field.value.as_deref() == Some("https://other.invalid/login")),
        "C-20 existing bind preserves its original URL"
    );
}

#[test]
fn c_20_new_login_is_committed_before_browser_release() {
    let (mut f, session, old_entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 21);
    let reply = f.core.confirm_web_totp_bind(WebTotpBindConfirm {
        bind_id,
        target: WebTotpBindTarget::NewLogin {
            title: "Synthetic new login".into(),
            username: "Synthetic new user".into(),
            url: "https://example.com/security/totp".into(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: false,
    });
    drive(&f.core, &mut f.platform, reply, client.now);
    assert_bind_release(&mut client, &mut f, 21);
    let all = entries(&f.core, &session, &Scope::All).unwrap();
    assert_eq!(all.len(), 2, "C-20 new bind creates exactly one login");
    let new_entry = all
        .iter()
        .find(|row| row.title.as_deref() == Some("Synthetic new login"))
        .unwrap();
    let code = f
        .core
        .workspace_read_totp(&session, &new_entry.id, NOW as i64)
        .unwrap()
        .unwrap();
    assert!(
        code.code.as_str() == "94287082",
        "C-20 new login exposes only committed TOTP"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &old_entry, NOW as i64)
            .unwrap()
            .is_none(),
        "C-20 new bind does not change another login"
    );
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        matches!(view.phase, WebTotpBindPhase::Completed { entry, filled: None, .. } if entry == new_entry.id),
        "C-20 completion identifies the committed new login"
    );
}

#[test]
fn c_21_lock_and_vault_switch_revoke_late_readback_release() {
    for switch in [false, true] {
        let (mut f, _, entry) = fixture();
        let mut client = Client::pair(&mut f);
        let bind_id = upload(&mut f, &mut client, 22);
        let (mut save, readback) = readback_pending(&mut f, &bind_id, &entry, client.now);
        let previous_vault = f.core.access_view().target.unwrap().id;
        let lock = f.core.lock();
        drive(&f.core, &mut f.platform, lock, client.now);
        if switch {
            f.select("/syn/a.kdbx");
            assert!(
                f.core.access_view().target.unwrap().id != previous_vault,
                "C-21 public lock and selection must actually change the target vault"
            );
        }
        save.execute(&mut f, readback, client.now);
        save.finish(&mut f, client.now);
        assert_no_release(&mut client, &mut f.platform);
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "C-21 revoked vault removes the bind view"
        );
    }
}

#[test]
fn c_21_cancel_and_disconnect_revoke_late_readback_release() {
    for disconnect in [false, true] {
        let (mut f, _, entry) = fixture();
        let mut client = Client::pair(&mut f);
        let bind_id = upload(&mut f, &mut client, 23);
        let (mut save, readback) = readback_pending(&mut f, &bind_id, &entry, client.now);
        let revoke = if disconnect {
            f.core.autofill_local_event(
                LocalIpcEvent::Disconnected {
                    connection_id: client.connection_id.clone(),
                },
                client.now,
            )
        } else {
            f.core.cancel_web_totp_bind(&bind_id)
        };
        drive(&f.core, &mut f.platform, revoke, client.now);
        save.execute(&mut f, readback, client.now);
        save.finish(&mut f, client.now);
        assert_no_release(&mut client, &mut f.platform);
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "C-21 cancelled connection removes the bind view"
        );
    }
}

#[test]
fn c_21_cancel_before_confirmation_preserves_source_and_revokes_confirm() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let bind_id = upload(&mut f, &mut client, 24);
    let cancel = client.send(&f, json!({"type":"cancel","requestId":request_id(24)}));
    drive(&f.core, &mut f.platform, cancel, client.now);
    assert_no_release(&mut client, &mut f.platform);
    let stale = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    drive(&f.core, &mut f.platform, stale, client.now);
    assert_no_release(&mut client, &mut f.platform);
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "C-21 cancelled preview does not write the source"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &entry, NOW as i64)
            .unwrap()
            .is_none(),
        "C-21 stale confirmation does not commit TOTP"
    );
}

fn password_request(kind: &str, sequence: u8) -> Value {
    json!({"type":kind,"requestId":request_id(sequence),"fieldSet":"password","intent":"fill","context":context()})
}

#[test]
fn c_22_verified_bind_preserves_owner_but_revokes_all_old_query_grants() {
    let (mut f, _, entry) = fixture();
    let mut owner = Client::pair(&mut f);
    let mut other = Client::pair_as(&mut f, 0x44);
    let owner_candidates = owner.exchange(&mut f, password_request("query", 25));
    let other_candidates = other.exchange(&mut f, password_request("query", 26));
    assert!(
        owner_candidates["type"] == "candidates" && other_candidates["type"] == "candidates",
        "C-22 both authenticated clients obtain old query grants"
    );
    let bind_id = upload(&mut f, &mut owner, 27);
    let save = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    drive(&f.core, &mut f.platform, save, owner.now);
    let other_invalidate = other.read(&mut f.platform);
    assert!(
        other_invalidate["type"] == "invalidate"
            && other_invalidate.get("preserveRequestId").is_none(),
        "C-22 another connection receives ordinary invalidation"
    );
    assert_bind_release(&mut owner, &mut f, 27);
    for (client, candidates, sequence) in [
        (&mut owner, owner_candidates, 25),
        (&mut other, other_candidates, 26),
    ] {
        let mut release = password_request("release", sequence);
        release["entryToken"] = candidates["items"][0]["entryToken"].clone();
        let denied = client.exchange(&mut f, release);
        assert!(
            denied["type"] == "error",
            "C-22 verified bind revokes every old query grant"
        );
    }
    let receipt = owner.send(
        &f,
        json!({"type":"webTotpFillResult","requestId":request_id(27),"filled":false}),
    );
    drive(&f.core, &mut f.platform, receipt, owner.now);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        matches!(
            view.phase,
            WebTotpBindPhase::Completed {
                filled: Some(false),
                ..
            }
        ),
        "C-22 preserved owner can report an unsuccessful browser fill"
    );
}

#[test]
fn c_23_locked_request_continues_only_after_native_unlock() {
    let (mut f, _, _) = fixture();
    let vault = f.core.access_view().target.unwrap().id;
    let mut client = Client::pair(&mut f);
    let lock = f.core.lock();
    drive(&f.core, &mut f.platform, lock, client.now);
    assert_no_release(&mut client, &mut f.platform);
    let image = qr_png(URI);
    let locked = client.exchange(&mut f, declaration(28, image.len()));
    assert!(
        locked["type"] == "locked" && locked["requestId"] == request_id(28),
        "C-23 locked request does not accept image bytes"
    );
    f.platform.set_window_visible(false);
    let activate = client.send(
        &f,
        json!({"type":"unlock","requestId":request_id(28),"context":context()}),
    );
    drive(&f.core, &mut f.platform, activate, client.now);
    assert!(
        f.platform.window_visible() && f.platform.sent_frames.is_empty(),
        "C-23 browser unlock only activates the native window"
    );
    let unlock = f.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: vault,
            secret: Zeroizing::new(PASSWORD.to_owned()),
        },
        client.now,
    );
    drive(&f.core, &mut f.platform, unlock, client.now);
    let ready = client.read(&mut f.platform);
    assert!(
        ready["type"] == "webTotpReady" && ready["requestId"] == request_id(28),
        "C-23 native unlock resumes the same upload request"
    );
    let bind_id = finish_upload(&mut f, &mut client, &request_id(28), &image);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        view.bind_id == bind_id && matches!(view.phase, WebTotpBindPhase::PendingConfirm),
        "C-23 resumed upload reaches native confirmation"
    );
}

#[test]
fn c_23_read_only_and_active_draft_reject_upload_without_writing() {
    for read_only in [true, false] {
        let (mut f, session, entry) = fixture_for(false, !read_only, "https://example.com/login");
        let mut client = Client::pair(&mut f);
        if !read_only {
            f.core
                .begin_draft(&session, draft::Target::Existing(entry))
                .unwrap();
        }
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        let image = qr_png(URI);
        let denied = client.exchange(&mut f, declaration(29, image.len()));
        let error = if read_only { "readOnly" } else { "draftActive" };
        assert!(
            denied["type"] == "error" && denied["code"] == error,
            "C-23 upload reports the current write restriction"
        );
        assert!(
            f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
            "C-23 write restriction preserves the source"
        );
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "C-23 rejected upload creates no bind preview"
        );
    }
}

#[test]
fn c_23_failed_and_uncertain_save_never_release_totp() {
    for uncertain in [false, true] {
        let (mut f, session, entry) = fixture();
        let mut client = Client::pair(&mut f);
        let bind_id = upload(&mut f, &mut client, 30);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        let mut save = SaveDriver::new(
            f.core
                .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false)),
        );
        let read = save.until_file_effect(&mut f, client.now);
        save.execute(&mut f, read, client.now);
        let replace = save.until_file_effect(&mut f, client.now);
        if uncertain {
            f.platform.set_write_uncertain(true);
            save.execute(&mut f, replace, client.now);
            save.finish(&mut f, client.now);
        } else {
            let Effect::AtomicReplace { token, .. } = replace else {
                panic!("expected atomic save capability");
            };
            assert!(f.core.claim_effect(token));
            let failure = f.core.report(
                Outcome::FileReplaced {
                    token,
                    result: Err(FileError::PermissionDenied),
                },
                client.now,
            );
            drive(&f.core, &mut f.platform, failure, client.now);
            save.finish(&mut f, client.now);
            assert!(
                f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
                "C-23 definite failure preserves the source"
            );
        }
        let mut plain_invalidated = false;
        while f
            .platform
            .sent_frames
            .iter()
            .any(|(recipient, _)| recipient == &client.connection_id)
        {
            let response = client.read(&mut f.platform);
            assert!(
                response["type"] != "webTotpReleased",
                "C-23 failed save must not release TOTP"
            );
            if response["type"] == "invalidate" {
                assert!(
                    response.get("preserveRequestId").is_none(),
                    "C-23 uncertain save must not preserve a release request"
                );
                plain_invalidated = true;
            }
        }
        if uncertain {
            assert!(
                plain_invalidated,
                "C-23 uncertain publication invalidates every browser grant"
            );
        }
        let view = f
            .core
            .web_totp_bind_view(NOW as i64)
            .expect("C-23 failed save must preserve its public recovery bind view");
        if uncertain {
            assert!(
                matches!(
                    view.phase,
                    WebTotpBindPhase::Failed {
                        error: WebTotpBindError::ReadbackUncertain
                    }
                ),
                "C-23 uncertain publication is not completed"
            );
            assert!(
                f.core.save_block_kind() == Some(save::SaveBlockKind::OutcomeUncertain),
                "C-23 uncertain publication blocks later saves"
            );
            assert!(
                matches!(
                    f.core.retry_web_totp_readback(&session, &bind_id),
                    Err(save::Error::OutcomeUncertain)
                ),
                "non-retryable uncertain save must reject readback retry"
            );
        } else {
            assert!(
                matches!(
                    view.phase,
                    WebTotpBindPhase::Failed {
                        error: WebTotpBindError::SaveFailed
                    }
                ),
                "C-23 definite failure is typed"
            );
        }
        assert!(
            f.core
                .workspace_read_totp(&session, &entry, NOW as i64)
                .unwrap()
                .is_none(),
            "C-23 unverified save never updates committed TOTP"
        );
    }
}

#[test]
fn c_23_cancel_and_dismiss_revoke_authenticated_release_before_send_claim() {
    for dismiss in [false, true] {
        let (mut f, _, entry) = fixture();
        let mut client = Client::pair(&mut f);
        let bind_id = upload(&mut f, &mut client, 31);
        let (mut save, readback) = readback_pending(&mut f, &bind_id, &entry, client.now);
        save.execute(&mut f, readback, client.now);
        let invalidate = save.until_ipc_send(&mut f, client.now);
        save.execute(&mut f, invalidate, client.now);
        let preserved = client.read(&mut f.platform);
        assert!(
            preserved["type"] == "invalidate" && preserved["preserveRequestId"] == request_id(31),
            "C-23 authenticated save preserves its owner before release"
        );
        let release = save.until_ipc_send(&mut f, client.now);
        let Effect::LocalIpcSend { token, .. } = &release else {
            panic!("expected encrypted release send capability");
        };
        let cancel = if dismiss {
            f.core.dismiss_web_totp_bind(&bind_id)
        } else {
            f.core.cancel_web_totp_bind(&bind_id)
        };
        drive(&f.core, &mut f.platform, cancel, client.now);
        assert!(
            !f.core.claim_effect(*token),
            "C-23 cancelled bind revokes an authenticated but unclaimed release"
        );
        save.execute(&mut f, release, client.now);
        save.finish(&mut f, client.now);
        assert_no_release(&mut client, &mut f.platform);
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "C-23 dismissed bind removes its result view"
        );
    }
}

fn edit_notes(f: &Fixture, session: &str, entry: &str) -> draft::Revision {
    let draft = f
        .core
        .begin_draft(session, draft::Target::Existing(entry.to_owned()))
        .unwrap();
    f.core
        .update_draft(
            session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::NOTES.into(),
                value: Zeroizing::new("Synthetic later notes".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision
}

#[test]
fn c_22_unrelated_save_revokes_pending_bind_without_releasing_totp() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 32);
    let revision = edit_notes(&f, &session, &entry);
    let unrelated = f.core.request_draft_save(&session, &revision).unwrap();
    drive(&f.core, &mut f.platform, unrelated, client.now);
    let invalidate = client.read(&mut f.platform);
    assert!(
        invalidate["type"] == "invalidate" && invalidate.get("preserveRequestId").is_none(),
        "C-22 unrelated save follows ordinary browser invalidation"
    );
    assert_no_release(&mut client, &mut f.platform);
    let stale = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    drive(&f.core, &mut f.platform, stale, client.now);
    assert_no_release(&mut client, &mut f.platform);
    assert!(
        f.core.web_totp_bind_view(NOW as i64).is_none(),
        "C-22 unrelated save revokes the pending bind view"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &entry, NOW as i64)
            .unwrap()
            .is_none(),
        "C-22 stale bind must not add TOTP after unrelated save"
    );
    let detail = f.core.workspace_entry(&session, &entry).unwrap();
    assert!(
        detail.fields.iter().any(|field| field.key == fields::NOTES
            && field.value.as_deref() == Some("Synthetic later notes")),
        "C-22 unrelated save keeps its own committed edit"
    );
}

#[test]
fn c_23_save_block_rejects_a_new_upload_without_writing() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let revision = edit_notes(&f, &session, &entry);
    let source = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    f.platform.add_file(VAULT, &source, true);
    let unrelated = f.core.request_draft_save(&session, &revision).unwrap();
    drive(&f.core, &mut f.platform, unrelated, client.now);
    assert!(
        f.core.save_block_kind() == Some(save::SaveBlockKind::ExternalModification),
        "C-23 external replacement establishes the public save block"
    );
    f.core.discard_draft(&session, &revision).unwrap();
    let image = qr_png(URI);
    let denied = client.exchange(&mut f, declaration(33, image.len()));
    assert!(
        denied["type"] == "error" && denied["code"] == "saveBlocked",
        "C-23 blocked save rejects browser image capture"
    );
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(source.as_slice()),
        "C-23 rejected upload preserves the replaced source"
    );
    assert!(
        f.core.web_totp_bind_view(NOW as i64).is_none(),
        "C-23 rejected upload creates no bind view"
    );
}

#[test]
fn c_23_busy_upload_does_not_replace_its_original_request() {
    let (mut f, _, _) = fixture();
    let mut client = Client::pair(&mut f);
    let image = qr_png(URI);
    let ack = client.exchange(&mut f, declaration(34, image.len()));
    assert!(
        ack["type"] == "webTotpAck",
        "busy test starts one valid upload"
    );
    for sequence in [34, 35] {
        let busy = client.exchange(&mut f, declaration(sequence, image.len()));
        assert!(
            busy["type"] == "error" && busy["code"] == "busy",
            "busy upload rejects another declaration"
        );
    }
    let bind_id = finish_upload(&mut f, &mut client, &request_id(34), &image);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        view.bind_id == bind_id && view.request_id == request_id(34),
        "busy admission preserves the original upload"
    );
}

#[test]
fn c_23_request_id_requires_canonical_unpadded_sixteen_bytes() {
    let mut trailing_bits = request_id(0);
    trailing_bits.pop();
    trailing_bits.push('B');
    for invalid in [
        String::new(),
        URL_SAFE_NO_PAD.encode([1; 15]),
        URL_SAFE_NO_PAD.encode([1; 17]),
        format!("{}==", request_id(0)),
        trailing_bits,
        "++++++++++++++++++++++".to_owned(),
        format!("{}\n", request_id(0)),
    ] {
        let (mut f, _, _) = fixture();
        let mut client = Client::pair(&mut f);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        let mut begin = declaration(36, 1);
        begin["requestId"] = json!(invalid);
        let rejected = client.send(&f, begin);
        assert!(
            !rejected.effects.iter().any(|effect| matches!(
                effect,
                Effect::ReadFile { .. } | Effect::AtomicReplace { .. } | Effect::ActivateWindow
            )),
            "malformed request ID must not start upload side effects"
        );
        drive(&f.core, &mut f.platform, rejected, client.now);
        assert_no_release(&mut client, &mut f.platform);
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "malformed request ID creates no bind view"
        );
        assert!(
            f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
            "malformed request ID preserves the source"
        );
        let accepted = client.exchange(&mut f, declaration(36, 1));
        assert!(
            accepted["type"] == "webTotpAck",
            "malformed ID must not reserve the upload slot"
        );
    }
}

#[test]
fn c_23_unknown_fields_and_page_origin_mismatch_are_rejected() {
    for variant in 0..7 {
        let (mut f, _, _) = fixture();
        let mut client = Client::pair(&mut f);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        let mut begin = declaration(37, 1);
        let expected = match variant {
            0 => {
                begin["unexpected"] = json!(true);
                "invalidUpload"
            }
            1 => {
                begin["context"]["unexpected"] = json!(true);
                "invalidUpload"
            }
            2 => {
                begin["pageUrl"] = json!("https://other.invalid/totp");
                "denied"
            }
            3 => {
                begin["pageUrl"] = json!("https://synthetic@example.com/totp");
                "denied"
            }
            4 => {
                begin["context"]["topOrigin"] = json!("https://example.com/path");
                "denied"
            }
            5 => {
                begin["context"]["topOrigin"] = json!("https://other.invalid");
                "denied"
            }
            _ => {
                begin["context"]["documentId"] = json!("");
                "denied"
            }
        };
        let denied = client.exchange(&mut f, begin);
        assert!(
            denied["type"] == "error" && denied["code"] == expected,
            "strict upload admission rejects malformed metadata"
        );
        assert!(
            f.core.web_totp_bind_view(NOW as i64).is_none(),
            "invalid upload metadata creates no bind view"
        );
        assert!(
            f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
            "invalid upload metadata preserves the source"
        );
        let accepted = client.exchange(&mut f, declaration(38, 1));
        assert!(
            accepted["type"] == "webTotpAck",
            "invalid metadata must not reserve the upload slot"
        );
    }
}

#[test]
fn c_23_chunk_sequence_encoding_and_timeout_fail_without_writing() {
    for variant in 0..7 {
        let (mut f, _, _) = fixture();
        let mut client = Client::pair(&mut f);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        let begin = json!({"type":"webTotpBegin","requestId":request_id(39),"context":context(),
            "pageUrl":"https://example.com/totp","totalBytes":3,"chunkCount":2,"mime":"image/png"});
        let ack = client.exchange(&mut f, begin);
        assert!(
            ack["type"] == "webTotpAck" && ack["nextIndex"] == 0,
            "sequence test begins one bounded upload"
        );
        if matches!(variant, 1 | 2) {
            let ack = client.exchange(
                &mut f,
                json!({"type":"webTotpChunk","requestId":request_id(39),"index":0,"data":"AQ"}),
            );
            assert!(
                ack["type"] == "webTotpAck" && ack["nextIndex"] == 1,
                "non-final chunk advances exactly once"
            );
        }
        let (index, data, expected) = match variant {
            0 => (1, "AQI", "invalidUpload"),
            1 => (0, "AgM", "invalidUpload"),
            2 => (1, "Ag", "invalidUpload"),
            3 => (0, "AQ==", "invalidUpload"),
            4 => (0, "AR", "invalidUpload"),
            5 => {
                client.now += 15_000;
                (0, "AQ", "timeout")
            }
            _ => (0, "AQ", "invalidUpload"),
        };
        let mut chunk =
            json!({"type":"webTotpChunk","requestId":request_id(39),"index":index,"data":data});
        if variant == 6 {
            chunk["unexpected"] = json!(true);
        }
        let denied = client.exchange(&mut f, chunk);
        assert!(
            denied["type"] == "error" && denied["code"] == expected,
            "invalid sequence or encoding terminates the upload"
        );
        let view = f.core.web_totp_bind_view(client.now as i64).unwrap();
        let expected_error = if variant == 5 {
            WebTotpBindError::Timeout
        } else {
            WebTotpBindError::InvalidUpload
        };
        assert!(
            matches!(view.phase, WebTotpBindPhase::Failed { error } if error == expected_error),
            "upload failure reaches the typed public bind result"
        );
        assert!(
            f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
            "failed upload must not write the source"
        );
        assert_no_release(&mut client, &mut f.platform);
    }
}

#[test]
fn c_23_repeated_confirm_and_readback_do_not_save_or_release_twice() {
    let (mut f, _, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 40);
    let first = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    let duplicate = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    assert!(
        !duplicate.effects.iter().any(|effect| matches!(
            effect,
            Effect::ReadFile { .. } | Effect::AtomicReplace { .. }
        )),
        "repeated confirmation must not start another save"
    );
    drive(&f.core, &mut f.platform, duplicate, client.now);
    let mut save = SaveDriver::new(first);
    let read = save.until_file_effect(&mut f, client.now);
    save.execute(&mut f, read, client.now);
    let replace = save.until_file_effect(&mut f, client.now);
    save.execute(&mut f, replace, client.now);
    let readback = save.until_file_effect(&mut f, client.now);
    let Some(Outcome::FileRead { token, result }) =
        run_effect(&f.core, &mut f.platform, readback).0
    else {
        panic!("expected authenticated published file receipt");
    };
    let verified = f.core.report(
        Outcome::FileRead {
            token,
            result: result.clone(),
        },
        client.now,
    );
    save.effects.extend(verified.effects);
    save.finish(&mut f, client.now);
    assert_bind_release(&mut client, &mut f, 40);
    let duplicate_readback = f
        .core
        .report(Outcome::FileRead { token, result }, client.now);
    drive(&f.core, &mut f.platform, duplicate_readback, client.now);
    let duplicate_confirm = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    drive(&f.core, &mut f.platform, duplicate_confirm, client.now);
    assert!(
        f.platform.sent_frames.is_empty(),
        "repeated readback and confirmation must not emit another release"
    );
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        matches!(view.phase, WebTotpBindPhase::Completed { .. }),
        "repeated receipts preserve the completed result"
    );
}

#[test]
fn c_23_disconnect_notifies_ui_when_pending_bind_view_disappears() {
    let (mut f, _, _) = fixture();
    let mut client = Client::pair(&mut f);
    upload(&mut f, &mut client, 41);
    let disconnect = f.core.autofill_local_event(
        LocalIpcEvent::Disconnected {
            connection_id: client.connection_id.clone(),
        },
        client.now,
    );
    assert!(
        f.core.web_totp_bind_view(NOW as i64).is_none(),
        "disconnected client removes the pending bind view"
    );
    assert!(
        disconnect
            .events
            .iter()
            .any(|event| matches!(event, Event::WebTotpBindChanged)),
        "disconnect must notify UI that the pending bind view disappeared"
    );
    drive(&f.core, &mut f.platform, disconnect, client.now);
    assert_no_release(&mut client, &mut f.platform);
}

#[test]
fn c_23_upload_timeout_wake_notifies_ui_of_failed_bind_view() {
    let (mut f, _, _) = fixture();
    let mut client = Client::pair(&mut f);
    let ack = client.exchange(&mut f, declaration(42, 1));
    assert!(
        ack["type"] == "webTotpAck",
        "timeout test starts one bounded upload"
    );
    assert!(
        f.core.web_totp_bind_view(NOW as i64).is_none(),
        "incomplete upload exposes no bind preview"
    );
    client.now += 15_000;
    let wake = f.core.report(Outcome::Woke, client.now);
    let view = f
        .core
        .web_totp_bind_view(client.now as i64)
        .expect("expired upload exposes its typed failure result");
    assert!(
        matches!(
            view.phase,
            WebTotpBindPhase::Failed {
                error: WebTotpBindError::Timeout
            }
        ),
        "upload deadline changes the public bind result to timeout"
    );
    assert!(
        wake.events
            .iter()
            .any(|event| matches!(event, Event::WebTotpBindChanged)),
        "timeout wake must notify UI about the failed bind result"
    );
    drive(&f.core, &mut f.platform, wake, client.now);
    assert_no_release(&mut client, &mut f.platform);
}

#[test]
fn c_23_new_begin_expires_old_upload_without_waiting_for_wake() {
    let (mut f, _, _) = fixture();
    let mut client = Client::pair(&mut f);
    let ack = client.exchange(&mut f, declaration(43, 1));
    assert!(
        ack["type"] == "webTotpAck",
        "expiry test starts one bounded upload"
    );
    client.now += 15_000;
    let replacement = client.exchange(&mut f, declaration(44, 1));
    assert!(
        replacement["type"] == "webTotpAck"
            && replacement["requestId"] == request_id(44)
            && replacement["nextIndex"] == 0,
        "new begin expires the timed-out upload even when the scheduled wake did not arrive"
    );
}

fn fixture_with_entries(configure: impl FnOnce(&mut Database)) -> Fixture {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    configure(&mut db);
    let mut encrypted = Zeroizing::new(Vec::new());
    db.save(&mut *encrypted, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file(VAULT, &encrypted, true);
    let vault = f.open(VAULT);
    f.unlock(&vault, PASSWORD);
    f
}

#[test]
fn c_20_candidate_summary_never_exports_protected_title_or_username() {
    let mut f = fixture_with_entries(|db| {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_protected(fields::TITLE, "Synthetic protected title");
        entry.set_protected(fields::USERNAME, "Synthetic protected username");
        entry.set_unprotected(fields::URL, "https://example.com/login");
    });
    let mut client = Client::pair(&mut f);
    upload(&mut f, &mut client, 45);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert_eq!(
        view.entries.len(),
        1,
        "safe candidate summary keeps its selectable entry"
    );
    let candidate = &view.entries[0];
    assert!(
        candidate.title.is_empty() && candidate.username.is_empty(),
        "safe candidate summary must not export protected title or username values"
    );
}

#[test]
fn c_20_candidate_order_prioritizes_host_then_site_then_manual_before_title() {
    let mut f = fixture_with_entries(|db| {
        let mut root = db.root_mut();
        for (title, url) in [
            ("A synthetic manual", "https://other.invalid/login"),
            ("B synthetic site", "https://auth.example.com/login"),
            ("Z synthetic host", "https://example.com/login"),
        ] {
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, title);
            entry.set_unprotected(fields::URL, url);
        }
    });
    let mut client = Client::pair(&mut f);
    upload(&mut f, &mut client, 46);
    let view = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        view.entries.iter().map(|entry| entry.match_level).eq([
            WebTotpMatchLevel::Host,
            WebTotpMatchLevel::Site,
            WebTotpMatchLevel::Manual,
        ]),
        "candidate order must prioritize host, site and manual match level before title"
    );
}

fn idle_deadline(f: &Fixture) -> u64 {
    f.core
        .reschedule_settings_timers()
        .effects
        .into_iter()
        .filter_map(|effect| match effect {
            Effect::WakeAt { at_ms } => Some(at_ms),
            _ => None,
        })
        .min()
        .expect("unlocked synthetic vault publishes its actual idle deadline")
}

fn assert_pending_view_unchanged(f: &Fixture, bind_id: &str) {
    let view = f
        .core
        .web_totp_bind_view(NOW as i64)
        .expect("safe view query must not mutate the live pending bind");
    assert!(
        view.bind_id == bind_id && matches!(view.phase, WebTotpBindPhase::PendingConfirm),
        "invalid-time view query must preserve the live pending bind"
    );
    assert!(
        f.core.access_view().phase == AccessPhase::Unlocked,
        "safe view query must not perform an idle lock"
    );
}

#[test]
fn c_23_pending_safe_view_rejects_negative_time_and_request_end_without_mutation() {
    let (mut f, _, _) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 47);
    let request_end = NOW + 60_000;
    assert!(
        request_end < idle_deadline(&f),
        "request deadline precedes the actual idle deadline"
    );
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    for now in [-1, request_end as i64, request_end as i64 + 1] {
        assert!(
            f.core.web_totp_bind_view(now).is_none(),
            "pending safe view must reject negative time and the request deadline without a wake"
        );
        assert_pending_view_unchanged(&f, &bind_id);
    }
    assert!(
        f.platform.sent_frames.is_empty(),
        "safe view queries must not send browser responses"
    );
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "safe view queries must not write the source"
    );
}

#[test]
fn c_23_pending_safe_view_rejects_actual_idle_deadline_without_mutation() {
    let (mut f, _, _) = fixture();
    f.core.set_idle_timeout(IdleTimeout::OneMinute);
    let idle_at = idle_deadline(&f);
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 48);
    assert!(
        NOW < idle_at && idle_at < NOW + 60_000,
        "actual idle deadline isolates idle expiry from request expiry"
    );
    assert!(
        f.core.web_totp_bind_view(idle_at as i64 - 1).is_some(),
        "pending safe view remains available before the actual idle deadline"
    );
    for now in [idle_at as i64, idle_at as i64 + 1] {
        assert!(
            f.core.web_totp_bind_view(now).is_none(),
            "pending safe view must reject the actual idle deadline without a wake"
        );
        assert_pending_view_unchanged(&f, &bind_id);
    }
    assert!(
        f.platform.sent_frames.is_empty(),
        "idle-boundary view queries must not send browser responses"
    );
}

fn assert_terminal_view_time_bounds(f: &Fixture, bind_id: &str, uncertain: bool) {
    let request_end = NOW + 60_000;
    let idle_at = idle_deadline(f);
    assert!(
        request_end + 1 < idle_at,
        "terminal result has an idle window after request expiry"
    );
    for now in [NOW, request_end, request_end + 1, idle_at - 1] {
        let view = f
            .core
            .web_totp_bind_view(now as i64)
            .expect("terminal result must remain visible before actual idle expiry");
        assert!(
            view.bind_id == bind_id,
            "terminal time query keeps its result identity"
        );
        let expected_phase = if uncertain {
            matches!(
                view.phase,
                WebTotpBindPhase::Failed {
                    error: WebTotpBindError::ReadbackUncertain
                }
            )
        } else {
            matches!(view.phase, WebTotpBindPhase::Completed { .. })
        };
        assert!(
            expected_phase,
            "terminal time query preserves its result phase"
        );
        assert!(
            view.current_code.is_none() && view.valid_until_ms.is_none(),
            "terminal safe view must not expose a current TOTP code or code deadline"
        );
    }
    for now in [idle_at, idle_at + 1] {
        assert!(
            f.core.web_totp_bind_view(now as i64).is_none(),
            "terminal result safe view must reject actual idle expiry without a wake"
        );
        let live = f
            .core
            .web_totp_bind_view(NOW as i64)
            .expect("idle-boundary safe query must not mutate the retained terminal result");
        assert!(
            live.bind_id == bind_id,
            "idle-boundary safe query preserves terminal result identity"
        );
        assert!(
            f.core.access_view().phase == AccessPhase::Unlocked,
            "terminal safe view query must not lock the vault"
        );
    }
    assert!(
        f.platform.sent_frames.is_empty(),
        "terminal safe queries must not send browser responses"
    );
}

#[test]
fn c_23_completed_safe_view_survives_request_end_without_code_until_actual_idle() {
    let (mut f, _, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 49);
    let save = f
        .core
        .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
    drive(&f.core, &mut f.platform, save, client.now);
    assert_bind_release(&mut client, &mut f, 49);
    assert_terminal_view_time_bounds(&f, &bind_id, false);
    let wake = f.core.report(Outcome::Woke, NOW + 60_000);
    drive(&f.core, &mut f.platform, wake, NOW + 60_000);
    assert_terminal_view_time_bounds(&f, &bind_id, false);
}

#[test]
fn c_23_uncertain_safe_view_survives_request_end_without_code_until_actual_idle() {
    let (mut f, _, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 50);
    let mut save = SaveDriver::new(
        f.core
            .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false)),
    );
    let read = save.until_file_effect(&mut f, client.now);
    save.execute(&mut f, read, client.now);
    let replace = save.until_file_effect(&mut f, client.now);
    f.platform.set_write_uncertain(true);
    save.execute(&mut f, replace, client.now);
    save.finish(&mut f, client.now);
    assert_no_release(&mut client, &mut f.platform);
    assert_terminal_view_time_bounds(&f, &bind_id, true);
    let wake = f.core.report(Outcome::Woke, NOW + 60_000);
    drive(&f.core, &mut f.platform, wake, NOW + 60_000);
    assert_terminal_view_time_bounds(&f, &bind_id, true);
}

fn unresolved_bind_readback(
    f: &mut Fixture,
    bind_id: &str,
    entry: &str,
    published: bool,
    now: u64,
) {
    let mut save = SaveDriver::new(
        f.core
            .confirm_web_totp_bind(confirm(bind_id, entry, false, false)),
    );
    let read = save.until_file_effect(f, now);
    save.execute(f, read, now);
    let replace = save.until_file_effect(f, now);
    assert!(
        matches!(replace, Effect::AtomicReplace { .. }),
        "readback recovery fixture reaches its atomic publication"
    );
    if published {
        // A normal publication plus a failed first readback remains uncertain to the caller.
        save.execute(f, replace, now);
    } else {
        let Effect::AtomicReplace { token, .. } = replace else {
            unreachable!();
        };
        assert!(f.core.claim_effect(token));
        // The atomic provider reports ambiguity but the synthetic source remains original.
        let receipt = f.core.report(
            Outcome::FileReplaced {
                token,
                result: Err(FileError::OutcomeUncertain),
            },
            now,
        );
        save.effects.extend(receipt.effects);
    }
    let readback = save.until_file_effect(f, now);
    let Effect::ReadFile { token, .. } = readback else {
        panic!("expected first published readback");
    };
    let unreadable = f.core.report(
        Outcome::FileRead {
            token,
            result: Err(FileError::Io),
        },
        now,
    );
    save.effects.extend(unreadable.effects);
    save.finish(f, now);
    let view = f
        .core
        .web_totp_bind_view(now as i64)
        .expect("unresolved save exposes its retained bind recovery result");
    assert!(
        view.bind_id == bind_id && matches!(view.phase, WebTotpBindPhase::ReadbackUncertain),
        "failed first readback must remain recoverable through the public bind identity"
    );
}

fn drive_readback_only(f: &mut Fixture, reply: Reply, now: u64) -> bool {
    let mut effects: VecDeque<Effect> = reply.effects.into();
    let mut read_requested = false;
    let mut closed = false;
    let mut bind_changed = false;
    while let Some(effect) = effects.pop_front() {
        assert!(
            !matches!(
                effect,
                Effect::AtomicReplace { .. } | Effect::WriteNewFile { .. }
            ),
            "readback retry must not publish another database candidate"
        );
        read_requested |= matches!(effect, Effect::ReadFile { .. });
        closed |= matches!(effect, Effect::LocalIpcClose { .. });
        if let Some(outcome) = run_effect(&f.core, &mut f.platform, effect).0 {
            let reported = f.core.report(outcome, now);
            bind_changed |= reported
                .events
                .iter()
                .any(|event| matches!(event, Event::WebTotpBindChanged));
            effects.extend(reported.effects);
        }
    }
    assert!(
        read_requested,
        "readback retry must authenticate the current source through the file capability"
    );
    assert!(
        bind_changed,
        "authenticated recovery receipt must notify UI that the bind result changed"
    );
    closed
}

fn assert_only_plain_recovery_frames(client: &mut Client, platform: &mut FakePlatform) -> bool {
    let mut invalidated = false;
    while platform
        .sent_frames
        .iter()
        .any(|(recipient, _)| recipient == &client.connection_id)
    {
        let response = client.read(platform);
        assert!(
            response["type"] == "invalidate" && response.get("preserveRequestId").is_none(),
            "readback recovery may only send ordinary invalidation, never a new web TOTP response"
        );
        invalidated = true;
    }
    invalidated
}

#[test]
fn c_23_retry_web_totp_readback_published_completes_without_browser_release() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = upload(&mut f, &mut client, 51);
    unresolved_bind_readback(&mut f, &bind_id, &entry, true, client.now);
    assert_no_release(&mut client, &mut f.platform);
    let old_query = client.exchange(&mut f, password_request("query", 52));
    assert!(
        old_query["type"] == "candidates",
        "ordinary query can use the old committed snapshot during readback recovery"
    );
    assert!(
        matches!(
            f.core
                .retry_web_totp_readback(&session, "synthetic-wrong-bind"),
            Err(save::Error::Stale)
        ),
        "readback retry must reject the wrong public bind identity"
    );
    let retry = f
        .core
        .retry_web_totp_readback(&session, &bind_id)
        .expect("published unresolved bind must support public authenticated readback retry");
    let closed = drive_readback_only(&mut f, retry, client.now);
    let invalidated = assert_only_plain_recovery_frames(&mut client, &mut f.platform);
    assert!(
        closed || invalidated,
        "published recovery must normally revoke the old browser grants"
    );
    let view = f
        .core
        .web_totp_bind_view(NOW as i64)
        .expect("authenticated published recovery retains a safe completed result");
    assert!(
        matches!(
            view.phase,
            WebTotpBindPhase::Completed {
                filled: Some(false),
                ..
            }
        ),
        "published recovery must complete without requesting another browser fill"
    );
    assert!(
        view.current_code.is_none() && view.valid_until_ms.is_none(),
        "published recovery result must not expose a current TOTP code"
    );
    let code = f
        .core
        .workspace_read_totp(&session, &entry, NOW as i64)
        .unwrap()
        .expect("authenticated published recovery commits its stored TOTP");
    assert!(
        code.code.as_str() == "94287082",
        "published recovery commits the independent RFC TOTP vector"
    );
    let mut stale_release = password_request("release", 52);
    stale_release["entryToken"] = old_query["items"][0]["entryToken"].clone();
    let stale = client.send(&f, stale_release);
    drive(&f.core, &mut f.platform, stale, client.now);
    while f
        .platform
        .sent_frames
        .iter()
        .any(|(recipient, _)| recipient == &client.connection_id)
    {
        let response = client.read(&mut f.platform);
        assert!(
            response["type"] == "error" && response.get("fields").is_none(),
            "published recovery must reject every old ordinary query grant without releasing fields"
        );
    }
}

#[test]
fn c_23_retry_web_totp_readback_original_fails_without_browser_release() {
    let (mut f, session, entry) = fixture();
    let mut client = Client::pair(&mut f);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let bind_id = upload(&mut f, &mut client, 53);
    unresolved_bind_readback(&mut f, &bind_id, &entry, false, client.now);
    assert_no_release(&mut client, &mut f.platform);
    assert!(
        matches!(
            f.core
                .retry_web_totp_readback(&session, "synthetic-wrong-bind"),
            Err(save::Error::Stale)
        ),
        "original readback retry must reject the wrong public bind identity"
    );
    let retry = f
        .core
        .retry_web_totp_readback(&session, &bind_id)
        .expect("original unresolved bind must support public authenticated readback retry");
    drive_readback_only(&mut f, retry, client.now);
    assert_only_plain_recovery_frames(&mut client, &mut f.platform);
    let view = f
        .core
        .web_totp_bind_view(NOW as i64)
        .expect("authenticated original recovery retains a safe failed result");
    assert!(
        matches!(
            view.phase,
            WebTotpBindPhase::Failed {
                error: WebTotpBindError::SaveFailed
            }
        ),
        "authenticated original source means the bind save definitively failed"
    );
    assert!(
        view.current_code.is_none() && view.valid_until_ms.is_none(),
        "original recovery failure must not expose a current TOTP code"
    );
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "original recovery must not replace the source"
    );
    assert!(
        f.core
            .workspace_read_totp(&session, &entry, NOW as i64)
            .unwrap()
            .is_none(),
        "original recovery must not commit the unconfirmed TOTP candidate"
    );
}

#[test]
fn c_23_terminal_cancel_and_dismiss_only_clear_metadata_without_browser_frames() {
    for failed in [false, true] {
        for dismiss in [false, true] {
            let (mut f, _, entry) = fixture();
            let mut client = Client::pair(&mut f);
            let bind_id = upload(&mut f, &mut client, 54);
            let request = f
                .core
                .confirm_web_totp_bind(confirm(&bind_id, &entry, false, false));
            if failed {
                let mut save = SaveDriver::new(request);
                let read = save.until_file_effect(&mut f, client.now);
                save.execute(&mut f, read, client.now);
                let replace = save.until_file_effect(&mut f, client.now);
                let Effect::AtomicReplace { token, .. } = replace else {
                    panic!("expected atomic save capability");
                };
                assert!(f.core.claim_effect(token));
                let failure = f.core.report(
                    Outcome::FileReplaced {
                        token,
                        result: Err(FileError::PermissionDenied),
                    },
                    client.now,
                );
                drive(&f.core, &mut f.platform, failure, client.now);
                save.finish(&mut f, client.now);
                assert_no_release(&mut client, &mut f.platform);
            } else {
                drive(&f.core, &mut f.platform, request, client.now);
                assert_bind_release(&mut client, &mut f, 54);
            }
            assert!(
                f.platform.sent_frames.is_empty(),
                "terminal clear test drains all initial browser frames"
            );
            let before = f.core.web_totp_bind_view(NOW as i64).unwrap();
            let terminal = if failed {
                matches!(before.phase, WebTotpBindPhase::Failed { .. })
            } else {
                matches!(before.phase, WebTotpBindPhase::Completed { .. })
            };
            assert!(
                terminal,
                "terminal clear test starts from the completed or failed result"
            );
            let committed = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
            let clear = if dismiss {
                f.core.dismiss_web_totp_bind(&bind_id)
            } else {
                f.core.cancel_web_totp_bind(&bind_id)
            };
            assert!(
                clear
                    .events
                    .iter()
                    .any(|event| matches!(event, Event::WebTotpBindChanged)),
                "terminal clear must notify UI that result metadata disappeared"
            );
            assert!(
                f.core.web_totp_bind_view(NOW as i64).is_none(),
                "terminal clear removes only the public result metadata"
            );
            assert!(
                !clear
                    .effects
                    .iter()
                    .any(|effect| matches!(effect, Effect::LocalIpcSend { .. })),
                "terminal clear must not schedule cancelled or any other browser frame"
            );
            drive(&f.core, &mut f.platform, clear, client.now);
            assert!(
                f.platform.sent_frames.is_empty(),
                "terminal clear must not emit any new browser frame"
            );
            assert!(
                f.platform.file_bytes(VAULT).as_deref() == Some(committed.as_slice()),
                "terminal clear must preserve the committed database bytes"
            );
            assert!(
                f.core.access_view().phase == AccessPhase::Unlocked,
                "terminal clear must not lock the database"
            );
        }
    }
}

fn assert_invalid_new_login_then_valid_retry(
    title: String,
    username: String,
    url: String,
    expected_issue: save::Error,
    insecure_page: bool,
) {
    let (mut f, session, _) = fixture();
    let mut client = Client::pair(&mut f);
    let bind_id = if insecure_page {
        let image = qr_png(URI);
        let mut begin = declaration(55, image.len());
        begin["context"]["topOrigin"] = json!("http://example.com");
        begin["context"]["frameOrigin"] = json!("http://example.com");
        begin["pageUrl"] = json!("http://example.com/security/totp");
        let ack = client.exchange(&mut f, begin);
        assert!(
            ack["type"] == "webTotpAck",
            "validation test starts its valid HTTP-page upload"
        );
        finish_upload(&mut f, &mut client, &request_id(55), &image)
    } else {
        upload(&mut f, &mut client, 55)
    };
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let invalid = f.core.confirm_web_totp_bind(WebTotpBindConfirm {
        bind_id: bind_id.clone(),
        target: WebTotpBindTarget::NewLogin {
            title,
            username,
            url,
        },
        overwrite_confirmed: false,
        cross_site_confirmed: false,
    });
    assert!(
        invalid.events.iter().any(|event| matches!(event,
        Event::Save(save::Event::Failed(issue)) if issue == &expected_issue)),
        "invalid new login must report its typed local save issue without printing field values"
    );
    assert!(
        !invalid.effects.iter().any(|effect| matches!(
            effect,
            Effect::LocalIpcSend { .. } | Effect::ReadFile { .. } | Effect::AtomicReplace { .. }
        )),
        "invalid new login must not send a browser error or start database save"
    );
    drive(&f.core, &mut f.platform, invalid, client.now);
    assert!(
        f.platform.sent_frames.is_empty(),
        "invalid new login must emit zero outbound browser frames"
    );
    let pending = f.core.web_totp_bind_view(NOW as i64).unwrap();
    assert!(
        pending.bind_id == bind_id && matches!(pending.phase, WebTotpBindPhase::PendingConfirm),
        "invalid new login must retain the same pending browser request for local correction"
    );
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "invalid new login must preserve source bytes"
    );
    let valid_url = if insecure_page {
        "http://example.com/security/totp"
    } else {
        "https://example.com/security/totp"
    };
    let corrected = f.core.confirm_web_totp_bind(WebTotpBindConfirm {
        bind_id,
        target: WebTotpBindTarget::NewLogin {
            title: "Synthetic corrected login".into(),
            username: "Synthetic corrected user".into(),
            url: valid_url.into(),
        },
        overwrite_confirmed: false,
        cross_site_confirmed: false,
    });
    drive(&f.core, &mut f.platform, corrected, client.now);
    assert_bind_release(&mut client, &mut f, 55);
    let all = entries(&f.core, &session, &Scope::All).unwrap();
    assert_eq!(
        all.len(),
        2,
        "local correction must create exactly one new login"
    );
    let saved = all
        .iter()
        .find(|row| row.title.as_deref() == Some("Synthetic corrected login"))
        .unwrap();
    let code = f
        .core
        .workspace_read_totp(&session, &saved.id, NOW as i64)
        .unwrap()
        .unwrap();
    assert!(
        code.code.as_str() == "94287082",
        "local correction must authenticate and commit TOTP before browser release"
    );
}

#[test]
fn c_20_invalid_new_login_reports_local_issue_and_keeps_browser_request_for_valid_retry() {
    for (title, username, url, issue, insecure_page) in [
        (
            String::new(),
            "Synthetic user".into(),
            "https://example.com/login".into(),
            save::Error::TitleRequired,
            false,
        ),
        (
            " ".into(),
            "Synthetic user".into(),
            "https://example.com/login".into(),
            save::Error::TitleRequired,
            false,
        ),
        (
            "s".repeat(1025),
            "Synthetic user".into(),
            "https://example.com/login".into(),
            save::Error::Limit,
            false,
        ),
        (
            "Synthetic title".into(),
            "s".repeat(2049),
            "https://example.com/login".into(),
            save::Error::Limit,
            false,
        ),
        (
            "Synthetic title".into(),
            "Synthetic user".into(),
            format!("https://example.com/{}", "s".repeat(2049)),
            save::Error::Limit,
            false,
        ),
        (
            "Synthetic\ntitle".into(),
            "Synthetic user".into(),
            "https://example.com/login".into(),
            save::Error::Candidate,
            false,
        ),
        (
            "Synthetic title".into(),
            "Synthetic\nuser".into(),
            "https://example.com/login".into(),
            save::Error::Candidate,
            false,
        ),
        (
            "Synthetic title".into(),
            "Synthetic user".into(),
            "https://example.com/synthetic\npath".into(),
            save::Error::Candidate,
            false,
        ),
        (
            "Synthetic title".into(),
            "Synthetic user".into(),
            "synthetic invalid URL".into(),
            save::Error::Candidate,
            false,
        ),
        (
            "Synthetic title".into(),
            "Synthetic user".into(),
            "https://example.com/login".into(),
            save::Error::Candidate,
            true,
        ),
    ] {
        assert_invalid_new_login_then_valid_retry(title, username, url, issue, insecure_page);
    }
}
