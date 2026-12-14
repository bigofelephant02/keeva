use super::*;
use serde_json::{Value, json};
use std::sync::atomic::{AtomicU64, Ordering};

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

fn body(bytes: &[u8]) -> Vec<u8> {
    let value: Packet<'_> = serde_json::from_slice(bytes).unwrap();
    URL_SAFE_NO_PAD.decode(value.body).unwrap()
}

// Public interoperability vectors from the Chrome fixture (noiseprotocol 0.3.1).
// Verify the production codec, transcript, directions, nonces and pin checks.
#[test]
fn chrome_v1_responder_vectors() {
    let mut identity = Identity::generate().unwrap();
    *identity.private = std::array::from_fn(|n| (64 + n) as u8);
    identity.public = MontgomeryPoint::mul_base_clamped(*identity.private).to_bytes();
    let client_static = std::array::from_fn(|n| n as u8);
    let client_public = MontgomeryPoint::mul_base_clamped(client_static).to_bytes();
    identity.clients.insert(client_public, [4; 16]);
    let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
    let handshake = Builder::new(PROTOCOL.parse().unwrap())
        .local_private_key(identity.private.as_slice())
        .unwrap()
        .fixed_ephemeral_key_for_testing_only(&std::array::from_fn::<_, 32, _>(|n| (96 + n) as u8))
        .prologue(prologue.as_bytes())
        .unwrap()
        .build_responder()
        .unwrap();
    let mut ch = Channel::start(handshake, &identity, 3, Arc::new(FakeClock::default()));
    let inbound = |kind, data| packet(kind, &hex::decode(data).unwrap()).unwrap();
    let first = inbound(
        Kind::Handshake,
        "358072d6365880d1aeea329adf9121383851ed21a28e3b75e965d0d2cd1662540000000f",
    );
    let step = ch.receive(&first, &identity).unwrap();
    assert_eq!(
        hex::encode(body(&step.outbound[0])),
        "675dd574ed7789310b3d2e7681f3790b466c773b1521fecf36577958371ea52f612b92700b6794bc8668390588f9b69aaa554b7ccdbe3ec346313aca7e5165aace207dcf1ae219de79f258884acc4f085004115a91123093cd73b00b7dfeeb8e4b1e6ef9"
    );
    let last = inbound(
        Kind::Handshake,
        "c84510cdb41da99f2d84ead62432d2e3c5d5999ac4f4831b8ed64a162324fa728fda384d5677445d27662cbd3de2d29a228f33ad7bf44912236fac8a8a99ba34",
    );
    assert!(ch.receive(&last, &identity).unwrap().outbound.is_empty());
    let auth = inbound(
        Kind::Transport,
        "106f862ab49da0a22344622647e09084bdf635d96154d58f783071e4285f7c5164b93b08fe279513897861bacb",
    );
    let step = ch.receive(&auth, &identity).unwrap();
    assert!(step.ready);
    assert_eq!(
        hex::encode(body(&step.outbound[0])),
        "16b653f83801a5173daaafb4b2eb97f4777dcfbf7fc1df907c5842820311336e8db0dfcc90646fdaafdbe53c46"
    );
    assert_eq!(
        hex::encode(body(&step.outbound[1])),
        "1f1a205d7f9b4c1f2cc3865b06965fa45668d1e691731274ba470e011e45fa52"
    );
    let query = inbound(
        Kind::Transport,
        "54da543e678d7d77a7b69c5e47ab83e05c376d0df2b73991279adee37d1d8a908e3801989ad87469b530a6d23d61045f539fce728b8b99f56bd660d91bc560c9fb475ae2951d",
    );
    assert!(
        ch.receive(&query, &identity)
            .unwrap()
            .request
            .unwrap()
            .as_slice()
            == br#"{"type":"cancel","requestId":"AgICAgICAgICAgICAgICAg"}"#
    );
    let event = ch.send(br#"{"type":"invalidate"}"#, &identity).unwrap();
    assert_eq!(
        hex::encode(body(&event)),
        "0705ccbcd692059918fd01148e5fc1de529dfbf58ba9a7458aca060fdb389e0ce25d102afb"
    );
    assert!(ch.receive(&query, &identity).is_err());
    assert!(ch.authorized_client(&identity).is_none());
}

struct Exchange {
    ch: Channel,
    client: TransportState,
    clock: Arc<FakeClock>,
}
impl Exchange {
    fn new(identity: &Identity, private: &[u8; 32]) -> Self {
        Self::with_clock(identity, private, Arc::new(FakeClock::default()))
    }

    fn with_clock(identity: &Identity, private: &[u8; 32], clock: Arc<FakeClock>) -> Self {
        let mut ch = Channel::new(identity, clock.clone()).unwrap();
        let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
        let mut hs = Builder::new(PROTOCOL.parse().unwrap())
            .local_private_key(private)
            .unwrap()
            .prologue(prologue.as_bytes())
            .unwrap()
            .build_initiator()
            .unwrap();
        let mut data = [0; 256];
        let len = hs.write_message(&[0xff; 4], &mut data).unwrap();
        let step = ch
            .receive(&packet(Kind::Handshake, &data[..len]).unwrap(), identity)
            .unwrap();
        let len = hs
            .read_message(&body(&step.outbound[0]), &mut data)
            .unwrap();
        assert_eq!(&data[..len], &31u32.to_be_bytes());
        let len = hs.write_message(&[], &mut data).unwrap();
        ch.receive(&packet(Kind::Handshake, &data[..len]).unwrap(), identity)
            .unwrap();
        Self {
            ch,
            client: hs.into_transport_mode().unwrap(),
            clock,
        }
    }

    fn send(&mut self, identity: &Identity, message: Value) -> Result<ChannelStep, ChannelError> {
        let plain = serde_json::to_vec(&message).unwrap();
        let mut cipher = vec![0; plain.len() + 16];
        self.client.write_message(&plain, &mut cipher).unwrap();
        self.ch
            .receive(&packet(Kind::Transport, &cipher).unwrap(), identity)
    }

    fn read(&mut self, bytes: &[u8]) -> Value {
        let cipher = body(bytes);
        let mut plain = vec![0; cipher.len()];
        let len = self.client.read_message(&cipher, &mut plain).unwrap();
        serde_json::from_slice(&plain[..len]).unwrap()
    }

    fn prompt(&mut self, identity: &Identity) -> PairingPrompt {
        let step = self
            .send(identity, json!({"type":"auth","pinned":false}))
            .unwrap();
        assert_eq!(
            self.read(&step.outbound[0]),
            json!({"type":"auth", "pinned": false})
        );
        let step = self.send(identity, json!({"type":"pairRequest"})).unwrap();
        assert!(step.outbound.is_empty());
        assert!(step.persist.is_none());
        assert!(!step.ready);
        step.prompt.unwrap()
    }
}

#[test]
fn native_approval_ack_and_keychain_receipt_precede_access() {
    let identity = Identity::generate().unwrap();
    let mut flow = Exchange::new(&identity, &[9; 32]);
    let prompt = flow.prompt(&identity);
    assert!(flow.ch.approve("different").is_err());
    assert!(flow.ch.authorized_client(&identity).is_none());
    let step = flow.ch.approve(&prompt.pairing_id).unwrap();
    assert_eq!(flow.read(&step.outbound[0]), json!({"type":"paired"}));
    assert!(flow.ch.approve(&prompt.pairing_id).is_err());
    let step = flow.send(&identity, json!({"type":"pairAck"})).unwrap();
    assert!(step.outbound.is_empty());
    assert!(flow.ch.finish_pairing(&identity).is_err());
    let mut saved = Identity::decode(&step.persist.unwrap().encode()).unwrap();
    let step = flow.ch.finish_pairing(&saved).unwrap();
    assert!(step.ready);
    assert_eq!(flow.read(&step.outbound[0]), json!({"type":"ready"}));
    let old_id = flow.ch.authorized_client(&saved).unwrap();
    assert!(saved.paired_clients() == vec![old_id.clone()]);
    assert!(saved.revoke(&old_id));
    assert!(flow.ch.send(b"synthetic", &saved).is_err());
    let peer = MontgomeryPoint::mul_base_clamped([9; 32]).to_bytes();
    let (reenrolled, _) = saved.enroll(peer).unwrap();
    assert!(flow.ch.authorized_client(&reenrolled).is_none());
    assert!(flow.send(&reenrolled, json!({"type":"query"})).is_err());
    let mut reconnect = Exchange::new(&reenrolled, &[9; 32]);
    assert!(
        reconnect
            .send(&reenrolled, json!({"type":"auth","pinned":true}))
            .unwrap()
            .ready
    );
}

#[test]
fn rejects_premature_messages_and_expired_confirmation() {
    let id = Identity::generate().unwrap();
    let mut early = Exchange::new(&id, &[5; 32]);
    early.prompt(&id);
    assert!(early.send(&id, json!({"type":"pairAck"})).is_err());
    for message in [
        json!({"type":"pairRequest"}),
        json!({"type":"query"}),
        json!({"type":"release"}),
    ] {
        let mut waiting = Exchange::new(&id, &[5; 32]);
        let prompt = waiting.prompt(&id);
        assert!(waiting.ch.send(b"synthetic", &id).is_err());
        assert!(waiting.send(&id, message).is_err());
        assert!(waiting.ch.approve(&prompt.pairing_id).is_err());
    }
    let mut expired = Exchange::new(&id, &[5; 32]);
    let prompt = expired.prompt(&id);
    expired.clock.advance(ENROLLMENT_TIMEOUT_MS);
    assert!(expired.ch.expired());
    assert!(expired.ch.approve(&prompt.pairing_id).is_err());
    assert!(expired.send(&id, json!({"type":"pairAck"})).is_err());
}

#[test]
fn receipt_must_match_the_proposed_revision() {
    let initial = Identity::generate().unwrap();
    let mut flow = Exchange::new(&initial, &[5; 32]);
    let prompt = flow.prompt(&initial);
    flow.ch.approve(&prompt.pairing_id).unwrap();
    let proposal = flow
        .send(&initial, json!({"type":"pairAck"}))
        .unwrap()
        .persist
        .unwrap();
    let other_peer = MontgomeryPoint::mul_base_clamped([9; 32]).to_bytes();
    let (other_revision, _) = proposal.enroll(other_peer).unwrap();
    assert!(flow.ch.finish_pairing(&other_revision).is_err());
    assert!(flow.ch.authorized_client(&other_revision).is_none());
}

#[test]
fn one_sided_pins_require_an_explicit_pair_request() {
    let private = [5; 32];
    let peer = MontgomeryPoint::mul_base_clamped(private).to_bytes();
    let initial = Identity::generate().unwrap();
    let (known, _) = initial.enroll(peer).unwrap();
    for (identity, host_pinned, client_pinned) in [(&initial, false, true), (&known, true, false)] {
        let mut flow = Exchange::new(identity, &private);
        let auth = flow
            .send(identity, json!({"type":"auth", "pinned":client_pinned}))
            .unwrap();
        assert_eq!(
            flow.read(&auth.outbound[0]),
            json!({"type":"auth", "pinned":host_pinned})
        );
        assert!(!auth.ready && auth.prompt.is_none());
        assert!(flow.ch.authorized_client(identity).is_none());
        assert!(
            flow.send(identity, json!({"type":"pairRequest"}))
                .unwrap()
                .prompt
                .is_some()
        );
    }
}

#[test]
fn rejects_corrupt_records_and_invalid_outer_messages() {
    let identity = Identity::generate().unwrap();
    for input in [&[][..], b"KAF\x02", &[0; 43], &[0; 44], &[0; 4000]] {
        assert!(Identity::decode(input).is_err());
    }
    let mut bad_row = identity.encode();
    bad_row.extend_from_slice(&[0; 48]);
    assert!(Identity::decode(&bad_row).is_err());
    let mut weak = vec![0; 36];
    weak[35] = 15;
    let packet = packet(Kind::Handshake, &weak).unwrap();
    let mut ch = Channel::new(&identity, Arc::new(FakeClock::default())).unwrap();
    assert!(ch.receive(&packet, &identity).is_err());
    for invalid in [
        br#"{"v":2,"kind":"handshake","body":"AQ"}"#.as_slice(),
        br#"{"v":1,"kind":"handshake","body":"AQ=="}"#,
        br#"{"v":1,"kind":"handshake","body":"AQ","v":1}"#,
        br#"{"v":1,"kind":"transport","body":"AQ"}"#,
    ] {
        let mut ch = Channel::new(&identity, Arc::new(FakeClock::default())).unwrap();
        assert!(ch.receive(invalid, &identity).is_err());
        assert!(ch.expired());
    }
}

#[test]
fn concurrent_proposals_cannot_overwrite_a_committed_peer() {
    let identity = Identity::generate().unwrap();
    let host_b = Identity::generate().unwrap();
    let propose = |private| {
        let mut flow = Exchange::new(&identity, &private);
        let prompt = flow.prompt(&identity);
        flow.ch.approve(&prompt.pairing_id).unwrap();
        flow.send(&identity, json!({"type":"pairAck"}))
            .unwrap()
            .persist
            .unwrap()
    };
    let first = propose([7; 32]);
    let second = propose([8; 32]);
    assert!(first.is_successor_of(&identity));
    assert!(second.is_successor_of(&identity));
    assert!(!second.is_successor_of(&first));
    assert!(!first.is_successor_of(&host_b));

    let mut swapped = Exchange::new(&identity, &[8; 32]);
    assert!(
        swapped
            .send(&host_b, json!({"type":"auth", "pinned":false}))
            .is_err()
    );
}

#[test]
fn legacy_v1_client_keeps_the_original_capability_intersection() {
    let identity = Identity::generate().unwrap();
    let mut channel = Channel::new(&identity, Arc::new(FakeClock::default())).unwrap();
    let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
    let mut initiator = Builder::new(PROTOCOL.parse().unwrap())
        .local_private_key(&[0x44; 32])
        .unwrap()
        .prologue(prologue.as_bytes())
        .unwrap()
        .build_initiator()
        .unwrap();
    let mut buffer = [0u8; 256];
    let size = initiator
        .write_message(&15u32.to_be_bytes(), &mut buffer)
        .unwrap();
    let response = channel
        .receive(
            &packet(Kind::Handshake, &buffer[..size]).unwrap(),
            &identity,
        )
        .unwrap();
    let size = initiator
        .read_message(&body(&response.outbound[0]), &mut buffer)
        .unwrap();
    assert!(
        buffer[..size] == 15u32.to_be_bytes(),
        "v1 legacy client only negotiates its original capabilities"
    );
    assert!(
        channel.capabilities() == 15,
        "web binding is unavailable to legacy clients"
    );
}

#[test]
fn enrollment_deadline_uses_injected_clock_and_ready_channel_stays_active() {
    let identity = Identity::generate().unwrap();
    let clock = Arc::new(FakeClock::new(1_000));
    let mut flow = Exchange::with_clock(&identity, &[5; 32], clock.clone());
    let prompt = flow.prompt(&identity);

    clock.advance(ENROLLMENT_TIMEOUT_MS - 1);
    assert!(!flow.ch.expired());
    flow.ch.approve(&prompt.pairing_id).unwrap();

    clock.advance(1);
    assert!(flow.ch.expired());
    assert!(flow.send(&identity, json!({"type":"pairAck"})).is_err());

    let clock = Arc::new(FakeClock::new(2_000));
    let mut ready_flow = Exchange::with_clock(&identity, &[6; 32], clock.clone());
    let prompt = ready_flow.prompt(&identity);
    ready_flow.ch.approve(&prompt.pairing_id).unwrap();
    let step = ready_flow
        .send(&identity, json!({"type":"pairAck"}))
        .unwrap();
    let saved = step.persist.unwrap();
    ready_flow.ch.finish_pairing(&saved).unwrap();

    clock.advance(ENROLLMENT_TIMEOUT_MS * 10);
    assert!(!ready_flow.ch.expired());
    assert!(ready_flow.ch.send(br#"{"type":"ping"}"#, &saved).is_ok());
}
