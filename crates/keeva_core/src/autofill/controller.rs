//! Rust owns one registration and one transport identity per Core. Acquire this
//! mutex before the vault state. Never enter it from a `Core::with` closure.
use super::{Core, Event, Outcome, Reply, Token};
use crate::autofill::{AutofillView, registration::Registration, runtime::Runtime};
use keeva_platform::LocalIpcEvent;
use std::path::Path;

#[derive(Default)]
pub(super) struct Service {
    registration: Option<Registration>,
    runtime: Runtime,
    clock: Option<(u64, u64)>,
    epoch: u64,
    open: Option<Token>,
    stopped: bool,
}

impl Service {
    fn now(&mut self, supplied: Option<u64>, clock: &dyn crate::Clock) -> u64 {
        let monotonic_ms = clock.monotonic_ms();
        if let Some(now) = supplied {
            self.clock = Some((now, monotonic_ms));
            return now;
        }
        self.clock.map_or(0, |(now, at_monotonic_ms)| {
            now.saturating_add(monotonic_ms.saturating_sub(at_monotonic_ms))
        })
    }

    fn view(&self) -> AutofillView {
        let reg = self.registration.as_ref();
        AutofillView {
            enabled: reg.is_some_and(Registration::enabled),
            listening: reg.is_some_and(Registration::accepts_ipc),
            busy: reg.is_some_and(Registration::busy) || self.runtime.busy(),
            issue: reg
                .and_then(Registration::issue)
                .or_else(|| self.runtime.issue()),
            pairing: self.runtime.prompt(),
            client_ids: self.runtime.clients(),
        }
    }

    fn reconcile(&mut self, core: &Core, now: u64, reply: &mut Reply) {
        let (epoch, open, stopped, verified, failed, verified_passkey, failed_passkey) =
            core.with(|s| {
                // Android sessions own their receipts. Only a live web save may take one.
                let verified_passkey = if s
                    .save
                    .verified_passkey_create
                    .as_ref()
                    .is_some_and(|v| self.runtime.owns_web_passkey_save(&v.session_id))
                {
                    s.save.verified_passkey_create.take()
                } else {
                    None
                };
                let failed_passkey = if s
                    .save
                    .failed_passkey_create
                    .as_ref()
                    .is_some_and(|(id, _)| self.runtime.owns_web_passkey_save(id))
                {
                    s.save.failed_passkey_create.take()
                } else {
                    None
                };
                (
                    s.epoch,
                    s.unlocked.as_ref().map(|v| v.snapshot),
                    s.access.stopped,
                    s.save.verified_web_totp.take(),
                    s.save.failed_web_totp.take(),
                    verified_passkey,
                    failed_passkey,
                )
            });
        if let Some((bind_id, code)) = failed {
            self.runtime
                .failed_web_save(core, &bind_id, code.code(), now, reply);
            // Failed and uncertain saves never retain any browser grant. Their
            // safe terminal view is not a request or a release authorization.
            self.runtime.invalidate(core, now, reply);
        }
        if let Some((session_id, error)) = failed_passkey {
            self.runtime
                .failed_web_passkey_save(core, &session_id, error, now, reply);
        }
        if stopped && !self.stopped {
            self.stopped = true;
            if let Some(reg) = &mut self.registration {
                reply.effects.extend(reg.shutdown(core.autofill_token()));
            }
        }
        self.runtime.set_active(
            core,
            !stopped
                && self
                    .registration
                    .as_ref()
                    .is_some_and(Registration::accepts_ipc),
            now,
            reply,
        );
        if !stopped {
            if self.epoch != epoch || (self.open.is_some() && self.open != open) {
                let preserved_passkey = verified_passkey.as_ref().is_some_and(|save| {
                    save.epoch == epoch
                        && open == Some(save.new_snapshot)
                        && self.runtime.verified_web_passkey_save(
                            core, save, self.epoch, self.open, now, reply,
                        )
                });
                let preserved = preserved_passkey
                    || verified.as_ref().is_some_and(|save| {
                        save.epoch == epoch
                            && open == Some(save.new_snapshot)
                            && self
                                .runtime
                                .verified_web_save(core, save, self.epoch, self.open, now, reply)
                    });
                if !preserved {
                    self.runtime.invalidate(core, now, reply);
                    if let Some(save) = verified
                        .as_ref()
                        .filter(|save| save.epoch == epoch && open == Some(save.new_snapshot))
                    {
                        self.runtime.recovered_web_save(core, save, now, reply);
                    }
                }
            }
            if self.open.is_none() && open.is_some() {
                self.runtime.resume(core, now, reply);
            }
        }
        self.epoch = epoch;
        self.open = open;
    }
}

impl Core {
    pub fn web_passkey_create_view(&self) -> Option<crate::WebPasskeyCreateView> {
        let mut service = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let clock = self.clock_source();
        let now = service.now(None, clock.as_ref());
        service.runtime.web_passkey_view(self, now)
    }
    pub fn confirm_web_passkey_create(&self, confirm: crate::PasskeyCreateConfirm) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.confirm_web_passkey(self, confirm, now, r)
        })
    }
    pub fn cancel_web_passkey_create(&self, session_id: &str) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.cancel_web_passkey(self, session_id, now, r)
        })
    }

    pub fn web_totp_bind_view(&self, now_ms: i64) -> Option<crate::WebTotpBindView> {
        self.autofill
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .runtime
            .web_view(self, now_ms)
    }
    pub fn can_save_web_totp_bind(&self, confirm: crate::WebTotpBindConfirm) -> bool {
        let mut service = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let clock = self.clock_source();
        let now = service.now(None, clock.as_ref());
        service.runtime.can_save_web(self, &confirm, now)
    }
    pub fn confirm_web_totp_bind(&self, confirm: crate::WebTotpBindConfirm) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.confirm_web(self, confirm, now, r)
        })
    }
    pub fn cancel_web_totp_bind(&self, bind_id: &str) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.cancel_web(self, bind_id, now, r)
        })
    }
    pub fn dismiss_web_totp_bind(&self, bind_id: &str) -> Reply {
        self.cancel_web_totp_bind(bind_id)
    }

    pub(crate) fn autofill_token(&self) -> Token {
        self.with(|s| s.token())
    }

    fn autofill_action(
        &self,
        time: Option<u64>,
        f: impl FnOnce(&mut Service, u64, &mut Reply),
    ) -> Reply {
        let mut service = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let before = service.view();
        let clock = self.clock_source();
        let now = service.now(time, clock.as_ref());
        let mut reply = Reply::default();
        service.reconcile(self, now, &mut reply);
        f(&mut service, now, &mut reply);
        service.reconcile(self, now, &mut reply);
        if before != service.view() {
            reply.events.push(Event::AutofillChanged);
        }
        reply
    }

    pub fn autofill_view(&self) -> AutofillView {
        self.autofill
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .view()
    }

    pub(super) fn autofill_start(&self, dir: &Path) -> Reply {
        self.autofill_action(None, |s, _, r| {
            if s.registration.is_none() && !s.stopped {
                let mut reg = Registration::new(dir);
                r.effects.extend(reg.start(self.autofill_token()));
                s.registration = Some(reg);
            }
        })
    }

    // Hold the same lease as claim_send and claim_write across process shutdown.
    pub(super) fn autofill_shutdown(&self, shutdown: impl FnOnce() -> Reply) -> Reply {
        self.autofill_action(None, |_, _, reply| reply.append(shutdown()))
    }

    pub fn autofill_set_enabled(&self, enabled: bool) -> Reply {
        self.autofill_action(None, |s, now, reply| {
            if !s.stopped
                && let Some(reg) = &mut s.registration
            {
                reply
                    .effects
                    .extend(reg.set_enabled(enabled, self.autofill_token()));
                if enabled && reg.accepts_ipc() {
                    s.runtime.retry(self, now, reply);
                }
            }
        })
    }
    pub fn autofill_sync_appearance(&self) -> Reply {
        self.autofill_action(None, |s, now, r| s.runtime.appearance_changed(self, now, r))
    }
    pub fn autofill_decide_pairing(&self, id: &str, approved: bool) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.decide(self, id, approved, now, r)
        })
    }
    pub fn autofill_revoke_client(&self, id: &str) -> Reply {
        self.autofill_action(None, |s, now, r| s.runtime.revoke(self, id, now, r))
    }
    pub fn autofill_local_event(&self, event: LocalIpcEvent, now_ms: u64) -> Reply {
        let mut decode = None;
        let mut reply = self.autofill_action(Some(now_ms), |s, now, reply| {
            // Retire the expired vault before the request creates a locked-query lease.
            if matches!(event, LocalIpcEvent::Message { .. }) {
                self.with(|state| {
                    if state
                        .unlocked
                        .as_ref()
                        .is_some_and(|vault| now >= vault.lock_at_ms)
                    {
                        self.lock_state(state, reply, super::LockReason::Idle);
                    }
                });
                s.reconcile(self, now, reply);
            }
            decode = s.runtime.ipc(self, event, now, reply);
        });
        if let Some(mut job) = decode {
            let decoded = crate::autofill::decode_web_image(&job.bytes);
            job.bytes = crate::Zeroizing::new(Vec::new());
            let now = job.now.saturating_add(
                self.clock_source()
                    .monotonic_ms()
                    .saturating_sub(job.started_monotonic_ms),
            );
            reply.append(self.autofill_action(Some(now), |service, now, reply| {
                service
                    .runtime
                    .finish_web_decode(self, job, decoded, now, reply);
            }));
        }
        reply
    }

    pub(super) fn autofill_wake(&self) -> Reply {
        self.autofill_action(None, |s, now, reply| s.runtime.wake(self, now, reply))
    }

    pub(super) fn autofill_session_changed(&self, reply: &mut Reply) {
        let cancelled = reply.events.iter().any(|e| {
            matches!(
                e,
                Event::QuickUnlockFailed(super::QuickUnlockError::Keychain(
                    super::KeychainError::Cancelled
                ))
            )
        });
        reply.append(self.autofill_action(None, |s, now, r| {
            if cancelled {
                s.runtime.invalidate(self, now, r);
            }
        }));
    }

    pub(super) fn autofill_outcome(&self, outcome: &Outcome, now_ms: u64) -> (bool, Reply) {
        let mut handled = true;
        let reply = self.autofill_action(Some(now_ms), |s, now, r| match outcome {
            Outcome::LocalIpcListening { .. } | Outcome::LocalIpcStopped { .. } => {
                if let Some(reg) = &mut s.registration {
                    r.effects
                        .extend(reg.outcome(outcome, self.autofill_token()));
                }
            }
            Outcome::LocalIpcSent { token, result } => {
                s.runtime.report_sent(self, *token, result.is_ok(), now, r)
            }
            Outcome::LocalIpcClosed { .. } => (),
            Outcome::KeychainRead { .. } | Outcome::KeychainStored { .. } => {
                handled = s.runtime.report_keychain(self, outcome, now, r)
            }
            _ => handled = false,
        });
        (handled, reply)
    }

    pub(super) fn autofill_after_report(
        &self,
        now: u64,
        clipboard: Option<Token>,
        wake: bool,
        reply: &mut Reply,
    ) {
        reply.append(self.autofill_action(Some(now), |s, now, r| {
            if wake {
                s.runtime.wake(self, now, r);
            }
            if let Some(t) = clipboard {
                s.runtime.clipboard_reported(self, t, now, r);
            }
        }));
    }

    pub(super) fn autofill_claim(&self, token: Token) -> Option<bool> {
        let mut s = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let clock = self.clock_source();
        let now = s.now(None, clock.as_ref());
        if let Some(result) = s.runtime.claim_write(token, now) {
            return Some(result);
        }
        if let Some(result) = s.runtime.claim_copy(self, token, now) {
            return Some(result);
        }
        s.runtime.claim_send(self, token, now)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::autofill::{EXTENSION_ORIGIN, Identity, decode_test};
    use crate::{Clock, Effect, Zeroizing};
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
    use serde_json::{Value, json};
    use snow::{Builder, TransportState};
    use std::{
        collections::VecDeque,
        io::Cursor,
        sync::{
            Arc, Barrier,
            atomic::{AtomicU64, Ordering},
            mpsc,
        },
        thread,
        time::Duration,
    };
    const NOW: u64 = 59_000;
    const LINK: &str = "synthetic-web-decode";

    #[path = "web_passkey_tests.rs"]
    mod web_passkey;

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

    fn packet(kind: &str, cipher: &[u8]) -> Zeroizing<Vec<u8>> {
        Zeroizing::new(
            serde_json::to_vec(&json!({"v":1,"kind":kind,"body":URL_SAFE_NO_PAD.encode(cipher)}))
                .unwrap(),
        )
    }
    fn body(bytes: &[u8]) -> Vec<u8> {
        let envelope: Value = serde_json::from_slice(bytes).unwrap();
        URL_SAFE_NO_PAD
            .decode(envelope["body"].as_str().unwrap())
            .unwrap()
    }
    fn receive(core: &Core, bytes: Zeroizing<Vec<u8>>) -> Reply {
        core.autofill_local_event(
            LocalIpcEvent::Message {
                connection_id: LINK.into(),
                bytes,
            },
            NOW,
        )
    }
    fn deliver(core: &Core, reply: Reply) -> Vec<Zeroizing<Vec<u8>>> {
        let mut effects: VecDeque<_> = reply.effects.into();
        let mut frames = Vec::new();
        while let Some(effect) = effects.pop_front() {
            if let Effect::LocalIpcSend { token, bytes, .. } = effect {
                assert!(core.claim_effect(token), "synthetic IPC send is authorized");
                frames.push(bytes);
                effects.extend(
                    core.report(
                        Outcome::LocalIpcSent {
                            token,
                            result: Ok(()),
                        },
                        NOW,
                    )
                    .effects,
                );
            }
        }
        frames
    }
    fn plaintext(client: &mut TransportState, frame: &[u8]) -> Value {
        let cipher = body(frame);
        let mut plain = Zeroizing::new(vec![0; cipher.len()]);
        let size = client.read_message(&cipher, &mut plain).unwrap();
        serde_json::from_slice(&plain[..size]).unwrap()
    }
    fn command(client: &mut TransportState, value: Value) -> Zeroizing<Vec<u8>> {
        let plain = Zeroizing::new(serde_json::to_vec(&value).unwrap());
        let mut cipher = vec![0; plain.len() + 16];
        let size = client.write_message(&plain, &mut cipher).unwrap();
        packet("transport", &cipher[..size])
    }
    fn setup() -> (Arc<Core>, tempfile::TempDir, TransportState) {
        setup_with_clock(Arc::new(crate::SystemClock::default()))
    }

    fn setup_with_clock(
        clock: Arc<dyn crate::Clock>,
    ) -> (Arc<Core>, tempfile::TempDir, TransportState) {
        setup_with_capabilities(clock, 31)
    }

    fn setup_with_capabilities(
        clock: Arc<dyn crate::Clock>,
        capabilities: u32,
    ) -> (Arc<Core>, tempfile::TempDir, TransportState) {
        setup_with_fixture(clock, capabilities, &crate::session::tests::fixture())
    }

    fn setup_with_fixture(
        clock: Arc<dyn crate::Clock>,
        capabilities: u32,
        fixture: &[u8],
    ) -> (Arc<Core>, tempfile::TempDir, TransportState) {
        let directory = tempfile::tempdir().unwrap();
        let core = Arc::new(Core::with_config_and_clock(
            crate::CoreConfig::default(),
            clock,
        ));
        core.start(directory.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            directory.path(),
            fixture,
            crate::session::tests::PASSWORD,
            NOW,
        );
        let enable = core.autofill_set_enabled(true);
        let listen = enable
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::LocalIpcListen { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        let listening = core.report(
            Outcome::LocalIpcListening {
                token: listen,
                result: Ok(()),
            },
            NOW,
        );
        let read = listening
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::KeychainGet { token, account, .. }
                    if account == crate::autofill::runtime::IDENTITY_ACCOUNT =>
                {
                    Some(token)
                }
                _ => None,
            })
            .unwrap();
        let private = [0x33; 32];
        let identity = Identity::generate().unwrap();
        core.report(
            Outcome::KeychainRead {
                token: read,
                result: Ok(identity.encode()),
            },
            NOW,
        );
        core.autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id: LINK.into(),
                peer: "synthetic-verified-peer".into(),
            },
            NOW,
        );
        let prologue = format!("Keeva/Chrome/v1\n{EXTENSION_ORIGIN}");
        let mut handshake = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap())
            .local_private_key(&private)
            .unwrap()
            .prologue(prologue.as_bytes())
            .unwrap()
            .build_initiator()
            .unwrap();
        let mut buffer = [0; 256];
        let size = handshake
            .write_message(&capabilities.to_be_bytes(), &mut buffer)
            .unwrap();
        let frames = deliver(&core, receive(&core, packet("handshake", &buffer[..size])));
        handshake
            .read_message(&body(&frames[0]), &mut buffer)
            .unwrap();
        let size = handshake.write_message(&[], &mut buffer).unwrap();
        deliver(&core, receive(&core, packet("handshake", &buffer[..size])));
        let mut client = handshake.into_transport_mode().unwrap();
        let frames = deliver(
            &core,
            receive(
                &core,
                command(&mut client, json!({"type":"auth","pinned":false})),
            ),
        );
        for frame in frames {
            plaintext(&mut client, &frame);
        }
        deliver(
            &core,
            receive(&core, command(&mut client, json!({"type":"pairRequest"}))),
        );
        let prompt = core.autofill_view().pairing.unwrap();
        let frames = deliver(
            &core,
            core.autofill_decide_pairing(&prompt.pairing_id, true),
        );
        for frame in frames {
            plaintext(&mut client, &frame);
        }
        let ack = receive(&core, command(&mut client, json!({"type":"pairAck"})));
        let token = ack
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::KeychainPut { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(token));
        let frames = deliver(
            &core,
            core.report(
                Outcome::KeychainStored {
                    token,
                    result: Ok(()),
                },
                NOW,
            ),
        );
        for frame in frames {
            plaintext(&mut client, &frame);
        }
        (core, directory, client)
    }
    fn request_id() -> String {
        URL_SAFE_NO_PAD.encode([7; 16])
    }
    fn context() -> Value {
        json!({"tabId":1,"frameId":0,"documentId":"synthetic-document","topDocumentId":"synthetic-document","topOrigin":"https://example.invalid","frameOrigin":"https://example.invalid"})
    }
    fn image(account: &str) -> Zeroizing<Vec<u8>> {
        let uri = Zeroizing::new(format!(
            "otpauth://totp/Synthetic:{account}?secret=JBSWY3DPEHPK3PXP"
        ));
        let qr = qrcode::QrCode::new(uri.as_bytes()).unwrap();
        let edge = qr.width() as u32;
        let pixels = image::GrayImage::from_fn((edge + 8) * 5, (edge + 8) * 5, |x, y| {
            let x = x / 5;
            let y = y / 5;
            let dark = x >= 4
                && y >= 4
                && x < edge + 4
                && y < edge + 4
                && qr[((x - 4) as usize, (y - 4) as usize)] == qrcode::Color::Dark;
            image::Luma([if dark { 0 } else { 255 }])
        });
        let mut bytes = Cursor::new(Vec::new());
        image::DynamicImage::ImageLuma8(pixels)
            .write_to(&mut bytes, image::ImageFormat::Png)
            .unwrap();
        Zeroizing::new(bytes.into_inner())
    }
    fn begin(core: &Core, client: &mut TransportState, bytes: &[u8]) {
        let frames = deliver(
            core,
            receive(
                core,
                command(
                    client,
                    json!({"type":"webTotpBegin","requestId":request_id(),"context":context(),"pageUrl":"https://example.invalid/totp","totalBytes":bytes.len(),"chunkCount":1,"mime":"image/png"}),
                ),
            ),
        );
        assert!(
            plaintext(client, &frames[0])["type"] == "webTotpAck",
            "synthetic capture begins"
        );
    }
    fn chunk(client: &mut TransportState, bytes: &[u8]) -> Zeroizing<Vec<u8>> {
        command(
            client,
            json!({"type":"webTotpChunk","requestId":request_id(),"index":0,"data":URL_SAFE_NO_PAD.encode(bytes)}),
        )
    }
    fn block_decoder(entered: mpsc::Sender<()>, release: Arc<Barrier>) {
        decode_test::install(Box::new(move |bytes| {
            entered.send(()).unwrap();
            release.wait();
            crate::totp::qr::decode(
                bytes,
                &crate::totp::qr::Limits {
                    max_bytes: crate::autofill::web_totp::MAX_UPLOAD_BYTES,
                    ..Default::default()
                },
            )
        }));
    }
    #[test]
    fn real_core_lock_completes_while_web_decode_is_blocked() {
        let (core, _directory, mut client) = setup();
        let bytes = image("A");
        begin(&core, &mut client, &bytes);
        let incoming = chunk(&mut client, &bytes);
        let release = Arc::new(Barrier::new(2));
        let (entered_tx, entered_rx) = mpsc::channel();
        let decoding_core = Arc::clone(&core);
        let decoding_release = Arc::clone(&release);
        let decoding = thread::spawn(move || {
            block_decoder(entered_tx, decoding_release);
            receive(&decoding_core, incoming)
        });
        entered_rx
            .recv_timeout(Duration::from_secs(5))
            .expect("real IPC enters QR decoder");
        let (locked_tx, locked_rx) = mpsc::channel();
        let locking_core = Arc::clone(&core);
        let locking = thread::spawn(move || {
            locked_tx.send(locking_core.lock()).unwrap();
        });
        let completed = locked_rx.recv_timeout(Duration::from_secs(2));
        release.wait();
        let late = decoding.join().unwrap();
        locking.join().unwrap();
        assert!(
            completed.is_ok(),
            "real Core::lock must complete before the QR decoder is released"
        );
        assert!(
            !late.effects.iter().any(|effect| matches!(
                effect,
                Effect::ActivateWindow | Effect::LocalIpcSend { .. }
            )),
            "late decode cannot publish or activate the bind window"
        );
        assert!(
            core.web_totp_bind_view(NOW as i64).is_none(),
            "real lock revokes the late decoded configuration"
        );
    }

    #[test]
    fn cancelled_decode_cannot_revive_same_connection_reused_request_id() {
        let (core, _directory, mut client) = setup();
        let image_a = image("A");
        begin(&core, &mut client, &image_a);
        let chunk_a = chunk(&mut client, &image_a);
        let release_a = Arc::new(Barrier::new(2));
        let (entered_a_tx, entered_a_rx) = mpsc::channel();
        let worker_core = Arc::clone(&core);
        let worker_release = Arc::clone(&release_a);
        let worker_a = thread::spawn(move || {
            block_decoder(entered_a_tx, worker_release);
            receive(&worker_core, chunk_a)
        });
        entered_a_rx
            .recv_timeout(Duration::from_secs(5))
            .expect("first real IPC decoder entered");
        let frames = deliver(
            &core,
            receive(
                &core,
                command(
                    &mut client,
                    json!({"type":"cancel","requestId":request_id()}),
                ),
            ),
        );
        for frame in frames {
            plaintext(&mut client, &frame);
        }
        let image_b = image("B");
        begin(&core, &mut client, &image_b);
        let chunk_b = chunk(&mut client, &image_b);
        let release_b = Arc::new(Barrier::new(2));
        let (entered_b_tx, entered_b_rx) = mpsc::channel();
        let worker_core = Arc::clone(&core);
        let worker_release = Arc::clone(&release_b);
        let worker_b = thread::spawn(move || {
            block_decoder(entered_b_tx, worker_release);
            receive(&worker_core, chunk_b)
        });
        entered_b_rx
            .recv_timeout(Duration::from_secs(5))
            .expect("replacement real IPC decoder entered");
        release_a.wait();
        let late_a = worker_a.join().unwrap();
        let revived = late_a
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::LocalIpcSend { .. } | Effect::ActivateWindow));
        let prematurely_visible = core.web_totp_bind_view(NOW as i64).is_some();
        release_b.wait();
        let reply_b = worker_b.join().unwrap();
        assert!(
            !revived && !prematurely_visible,
            "cancelled old decode must not publish into replacement Decoding capture"
        );
        let frames = deliver(&core, reply_b);
        for frame in frames {
            assert!(
                plaintext(&mut client, &frame)["type"] == "webTotpPending",
                "only replacement decode may publish pending"
            );
        }
        let view = core.web_totp_bind_view(NOW as i64).unwrap();
        assert!(
            view.account == "B",
            "replacement capture keeps its own decoded account metadata"
        );
    }

    #[test]
    fn real_ipc_decode_uses_finish_time_for_idle_and_request_expiry() {
        for request_expiry in [false, true] {
            let clock = Arc::new(FakeClock::new(NOW));
            let (core, _directory, mut client) = setup_with_clock(clock.clone());
            core.configure(if request_expiry { 120_000 } else { 1_000 }, 1000);
            core.activity(NOW);
            let bytes = image("Time");
            begin(&core, &mut client, &bytes);
            let decode_clock = clock.clone();
            decode_test::install(Box::new(move |bytes| {
                decode_clock.advance(if request_expiry { 60_000 } else { 1_000 });
                crate::totp::qr::decode(
                    bytes,
                    &crate::totp::qr::Limits {
                        max_bytes: crate::autofill::web_totp::MAX_UPLOAD_BYTES,
                        ..Default::default()
                    },
                )
            }));
            let reply = receive(&core, chunk(&mut client, &bytes));
            assert!(
                !reply
                    .effects
                    .iter()
                    .any(|effect| matches!(effect, Effect::ActivateWindow)),
                "expired finish time cannot activate the window"
            );
            let frames = deliver(&core, reply);
            for frame in frames {
                let response = plaintext(&mut client, &frame);
                assert!(
                    response["type"] == "error",
                    "expired real IPC decode cannot publish pending"
                );
            }
            if let Some(view) = core.web_totp_bind_view(NOW as i64) {
                assert!(
                    matches!(view.phase, crate::WebTotpBindPhase::Failed { .. })
                        && view.current_code.is_none(),
                    "expired decode keeps no prepared code"
                );
            }
        }
    }

    #[test]
    fn caller_actions_without_now_advance_service_clock_via_injected_clock() {
        let clock = Arc::new(FakeClock::new(NOW));
        let (core, _directory, mut client) = setup_with_clock(clock.clone());
        core.configure(120_000, 1_000);
        core.activity(NOW);
        let bytes = image("PendingConfirm");
        begin(&core, &mut client, &bytes);
        let pending_reply = receive(&core, chunk(&mut client, &bytes));
        let frames = deliver(&core, pending_reply);
        assert_eq!(plaintext(&mut client, &frames[0])["type"], "webTotpPending");
        let view = core.web_totp_bind_view(NOW as i64).unwrap();

        clock.advance(60_000);
        let confirm = core.confirm_web_totp_bind(crate::WebTotpBindConfirm {
            bind_id: view.bind_id,
            target: crate::WebTotpBindTarget::NewLogin {
                title: "Synthetic".into(),
                username: "Synthetic".into(),
                url: "https://example.invalid/totp".into(),
            },
            overwrite_confirmed: false,
            cross_site_confirmed: false,
        });
        assert!(
            !confirm
                .effects
                .iter()
                .any(|e| matches!(e, Effect::ReadFile { .. } | Effect::AtomicReplace { .. }))
        );
        let frames = deliver(&core, confirm);
        assert_eq!(plaintext(&mut client, &frames[0])["code"], "timeout");
        let expired_view = core.web_totp_bind_view(NOW as i64).unwrap();
        assert!(matches!(
            expired_view.phase,
            crate::WebTotpBindPhase::Failed {
                error: crate::WebTotpBindError::Timeout
            }
        ));

        let wake_clock = Arc::new(FakeClock::new(NOW));
        let (core, _directory, mut client) = setup_with_clock(wake_clock.clone());
        core.configure(120_000, 1_000);
        core.activity(NOW);
        begin(&core, &mut client, &bytes);
        wake_clock.advance(crate::autofill::web_totp::UPLOAD_TIMEOUT_MS);
        let wake = core.system_event(crate::SystemEvent::DidWake);
        assert!(
            wake.events
                .iter()
                .any(|e| matches!(e, Event::WebTotpBindChanged))
        );
        let failed = core
            .web_totp_bind_view(wake_clock.wall_ms() as i64)
            .unwrap();
        assert!(matches!(
            failed.phase,
            crate::WebTotpBindPhase::Failed {
                error: crate::WebTotpBindError::Timeout
            }
        ));
    }

    #[test]
    fn per_snapshot_lookup_cache_is_shared_across_requests_bind_and_system_and_clears_on_lock() {
        let (core, _directory, mut client) = setup();
        assert_eq!(core.with(|s| s.system_fill.lookup_build_count()), 0);

        let browser_query = receive(
            &core,
            command(
                &mut client,
                json!({
                    "type": "query",
                    "requestId": request_id(),
                    "context": context(),
                    "intent": "fill",
                    "fieldSet": "usernamePassword",
                }),
            ),
        );
        let frames = deliver(&core, browser_query);
        assert_eq!(plaintext(&mut client, &frames[0])["type"], "candidates");
        assert_eq!(core.with(|s| s.system_fill.lookup_build_count()), 1);

        let sys_query = crate::SystemFillQuery {
            target: crate::SystemFillTarget {
                app_id: Some("com.android.chrome".into()),
                web_domain: Some("example.invalid".into()),
                web_scheme: Some("https".into()),
                web_origin_verified_by_os: false,
            },
            field_set: crate::SystemFillFieldSet::UsernamePassword,
            search: None,
            require_username_and_password: false,
        };
        let _ = core.system_autofill_query(&sys_query, NOW);
        assert_eq!(core.with(|s| s.system_fill.lookup_build_count()), 1);

        let bytes = image("CacheShare");
        begin(&core, &mut client, &bytes);
        let pending_reply = receive(&core, chunk(&mut client, &bytes));
        let _ = deliver(&core, pending_reply);
        let view = core.web_totp_bind_view(NOW as i64).unwrap();
        assert!(matches!(
            view.phase,
            crate::WebTotpBindPhase::PendingConfirm
        ));
        assert_eq!(core.with(|s| s.system_fill.lookup_build_count()), 1);

        core.lock();
        assert!(!core.with(|s| s.system_fill.has_lookup_cache()));
    }

    #[test]
    fn can_save_web_totp_bind_matches_confirm_validation_across_states() {
        let clock = Arc::new(FakeClock::new(NOW));
        let (core, _directory, mut client) = setup_with_clock(clock.clone());
        let bytes = image("CanSave");
        begin(&core, &mut client, &bytes);
        let frames = deliver(&core, receive(&core, chunk(&mut client, &bytes)));
        assert_eq!(plaintext(&mut client, &frames[0])["type"], "webTotpPending");

        let view = core.web_totp_bind_view(NOW as i64).unwrap();
        let valid = crate::WebTotpBindConfirm {
            bind_id: view.bind_id.clone(),
            target: crate::WebTotpBindTarget::NewLogin {
                title: "Synthetic".into(),
                username: "Synthetic".into(),
                url: "https://example.invalid/totp".into(),
            },
            overwrite_confirmed: false,
            cross_site_confirmed: false,
        };
        assert!(core.can_save_web_totp_bind(valid.clone()));
        assert!(!core.can_save_web_totp_bind(crate::WebTotpBindConfirm {
            bind_id: "wrong-bind".into(),
            ..valid.clone()
        }));
        assert!(!core.can_save_web_totp_bind(crate::WebTotpBindConfirm {
            target: crate::WebTotpBindTarget::NewLogin {
                title: "   ".into(),
                username: "Synthetic".into(),
                url: "https://example.invalid/totp".into(),
            },
            ..valid.clone()
        }));
        assert!(!core.can_save_web_totp_bind(crate::WebTotpBindConfirm {
            target: crate::WebTotpBindTarget::NewLogin {
                title: "Synthetic".into(),
                username: "Synthetic".into(),
                url: "ftp://example.invalid/totp".into(),
            },
            ..valid.clone()
        }));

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
        assert!(!core.can_save_web_totp_bind(valid.clone()));

        core.with(|s| {
            s.unlocked.as_mut().unwrap().drafts = Default::default();
            s.access.target.as_mut().unwrap().read_only = true;
        });
        assert!(!core.can_save_web_totp_bind(valid.clone()));

        core.with(|s| {
            s.access.target.as_mut().unwrap().read_only = false;
        });
        assert!(core.can_save_web_totp_bind(valid.clone()));
        clock.advance(60_000);
        assert!(!core.can_save_web_totp_bind(valid.clone()));

        let (locked_core, _dir2, mut client2) = setup();
        begin(&locked_core, &mut client2, &bytes);
        let _ = deliver(
            &locked_core,
            receive(&locked_core, chunk(&mut client2, &bytes)),
        );
        let locked_view = locked_core.web_totp_bind_view(NOW as i64).unwrap();
        let locked_valid = crate::WebTotpBindConfirm {
            bind_id: locked_view.bind_id,
            ..valid
        };
        assert!(locked_core.can_save_web_totp_bind(locked_valid.clone()));
        locked_core.lock();
        assert!(!locked_core.can_save_web_totp_bind(locked_valid));
    }
}
