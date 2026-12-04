//! Noise XX responder and the two-sided pairing ceremony for a single connection.
mod identity;
pub use identity::Identity;

use super::EXTENSION_ORIGIN;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use curve25519_dalek::montgomery::MontgomeryPoint;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use snow::{Builder, HandshakeState, TransportState};
use std::time::{Duration, Instant};
use zeroize::Zeroizing;

const PROTOCOL: &str = "Noise_XX_25519_AESGCM_SHA256";
pub(super) const MAX_FRAME_BYTES: usize = 96 * 1024;
const MAX_NOISE: usize = 65535;
const CAPABILITIES: u32 = 15;
pub(super) const ENROLLMENT_TIMEOUT: Duration = Duration::from_secs(90);

#[derive(Debug, Copy, Clone, Eq, PartialEq)]
pub struct ChannelError;

/// Packet parsing, authentication and protocol errors never carry message data.
impl From<snow::Error> for ChannelError {
    fn from(_: snow::Error) -> Self {
        Self
    }
}

fn random<const N: usize>() -> Result<[u8; N], ChannelError> {
    let mut value = [0; N];
    getrandom::fill(&mut value).map_err(|_| ChannelError)?;
    Ok(value)
}

fn b64(bytes: &[u8]) -> String {
    URL_SAFE_NO_PAD.encode(bytes)
}
fn decode32(value: &str) -> Result<[u8; 32], ChannelError> {
    let mut result = [0; 32];
    if URL_SAFE_NO_PAD
        .decode_slice(value, &mut result)
        .map_err(|_| ChannelError)?
        != 32
    {
        return Err(ChannelError);
    }
    Ok(result)
}

fn valid_public_key(key: &[u8; 32]) -> bool {
    // RFC 7748 §6.1: small-order inputs yield zero with any clamped scalar.
    // This probe uses a public constant, independent of the host private key.
    MontgomeryPoint(*key).mul_clamped([0x42; 32]).to_bytes() != [0; 32]
}

fn digest(label: &[u8], parts: &[&[u8]]) -> [u8; 32] {
    let mut d = Sha256::new();
    d.update(label);
    for part in parts {
        d.update(part);
    }
    d.finalize().into()
}

fn commitment(role: u8, hash: &[u8; 32], nonce: &[u8; 32]) -> [u8; 32] {
    digest(b"Keelune/pair-commit/v1", &[&[role], hash, nonce])
}

#[derive(Serialize, Deserialize, PartialEq, Eq, Copy, Clone)]
#[serde(rename_all = "lowercase")]
enum Kind {
    Handshake,
    Transport,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Packet<'a> {
    v: u8,
    kind: Kind,
    body: &'a str,
}

fn packet(kind: Kind, bytes: &[u8]) -> Result<Vec<u8>, ChannelError> {
    serde_json::to_vec(&Packet {
        v: 1,
        kind,
        body: &b64(bytes),
    })
    .map_err(|_| ChannelError)
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase", deny_unknown_fields)]
enum Control {
    Auth { pinned: bool },
    PairCommit { digest: String },
    PairReveal { nonce: String },
    Paired {},
    PairAck {},
    Ready {},
}

#[derive(Clone, PartialEq, Eq)]
pub struct PairingPrompt {
    pub pairing_id: String,
    pub code: String,
}

#[derive(Default)]
pub struct ChannelStep {
    pub outbound: Vec<Vec<u8>>,
    pub prompt: Option<PairingPrompt>,
    /// Write the snapshot atomically, then call finish_pairing with the committed identity.
    pub persist: Option<Identity>,
    pub ready: bool,
    pub request: Option<Zeroizing<Vec<u8>>>,
}

enum Phase {
    Handshake(Box<HandshakeState>),
    Encrypted(Box<Encrypted>),
    Closed,
}

struct Encrypted {
    transport: TransportState,
    peer: [u8; 32],
    hash: [u8; 32],
    auth: Auth,
}

enum Auth {
    New,
    Commit,
    Reveal {
        client_commit: [u8; 32],
        nonce: [u8; 32],
    },
    Confirmation {
        pairing_id: String,
    },
    Ack,
    Saving([u8; 16]),
    Ready([u8; 16]),
}

pub struct Channel {
    phase: Phase,
    capabilities: u32,
    revision: u64,
    host_public: [u8; 32],
    deadline: Instant,
}

impl Channel {
    pub fn new(identity: &Identity) -> Result<Self, ChannelError> {
        let prologue = format!("Keelune/Chrome/v1\n{EXTENSION_ORIGIN}");
        let handshake = Builder::new(PROTOCOL.parse()?)
            .local_private_key(identity.private.as_slice())?
            .prologue(prologue.as_bytes())?
            .build_responder()?;
        Ok(Self::start(handshake, identity, CAPABILITIES))
    }

    fn start(handshake: HandshakeState, identity: &Identity, capabilities: u32) -> Self {
        Self {
            phase: Phase::Handshake(Box::new(handshake)),
            capabilities,
            revision: identity.revision,
            host_public: identity.public,
            deadline: Instant::now() + ENROLLMENT_TIMEOUT,
        }
    }

    pub fn capabilities(&self) -> u32 {
        self.capabilities
    }

    pub fn expired(&self) -> bool {
        match &self.phase {
            Phase::Closed => true,
            Phase::Encrypted(ch) if matches!(ch.auth, Auth::Ready(_)) => false,
            _ => Instant::now() >= self.deadline,
        }
    }

    pub fn authorized_client(&self, identity: &Identity) -> Option<String> {
        let Phase::Encrypted(ch) = &self.phase else {
            return None;
        };
        let Auth::Ready(id) = ch.auth else {
            return None;
        };
        (identity.public == self.host_public && identity.clients.get(&ch.peer) == Some(&id))
            .then(|| b64(&id))
    }

    pub fn receive(
        &mut self,
        bytes: &[u8],
        identity: &Identity,
    ) -> Result<ChannelStep, ChannelError> {
        let result = self.receive_inner(bytes, identity);
        if result.is_err() {
            self.phase = Phase::Closed;
        }
        result
    }

    fn receive_inner(
        &mut self,
        bytes: &[u8],
        identity: &Identity,
    ) -> Result<ChannelStep, ChannelError> {
        if self.expired() || identity.public != self.host_public || bytes.len() > MAX_FRAME_BYTES {
            return Err(ChannelError);
        }
        let packet: Packet<'_> = serde_json::from_slice(bytes).map_err(|_| ChannelError)?;
        if packet.v != 1 || packet.body.len() > 87_380 {
            return Err(ChannelError);
        }
        let cipher = URL_SAFE_NO_PAD
            .decode(packet.body)
            .map_err(|_| ChannelError)?;
        if cipher.is_empty() || cipher.len() > MAX_NOISE {
            return Err(ChannelError);
        }
        match (&mut self.phase, packet.kind) {
            (Phase::Handshake(_), Kind::Handshake) => self.handshake(&cipher),
            (Phase::Encrypted(ch), Kind::Transport) => {
                if !matches!(ch.auth, Auth::Ready(_)) && self.revision != identity.revision {
                    return Err(ChannelError);
                }
                let mut plain = Zeroizing::new(vec![0; cipher.len()]);
                let len = ch.transport.read_message(&cipher, &mut plain)?;
                plain.truncate(len);
                if let Auth::Ready(id) = ch.auth {
                    if identity.clients.get(&ch.peer) != Some(&id) {
                        return Err(ChannelError);
                    }
                    return Ok(ChannelStep {
                        request: Some(plain),
                        ..Default::default()
                    });
                }
                let control = serde_json::from_slice(&plain).map_err(|_| ChannelError)?;
                ch.control(control, identity)
            }
            _ => Err(ChannelError),
        }
    }

    fn handshake(&mut self, cipher: &[u8]) -> Result<ChannelStep, ChannelError> {
        let Phase::Handshake(mut hs) = std::mem::replace(&mut self.phase, Phase::Closed) else {
            return Err(ChannelError);
        };
        let mut plain = Zeroizing::new(vec![0; cipher.len()]);
        let len = hs.read_message(cipher, &mut plain)?;
        if !hs.is_handshake_finished() {
            if len != 4
                || !valid_public_key(
                    cipher
                        .get(..32)
                        .ok_or(ChannelError)?
                        .try_into()
                        .map_err(|_| ChannelError)?,
                )
            {
                return Err(ChannelError);
            }
            self.capabilities &=
                u32::from_be_bytes(plain[..4].try_into().map_err(|_| ChannelError)?);
            let mut out = [0; 128];
            let len = hs.write_message(&self.capabilities.to_be_bytes(), &mut out)?;
            self.phase = Phase::Handshake(hs);
            return Ok(ChannelStep {
                outbound: vec![packet(Kind::Handshake, &out[..len])?],
                ..Default::default()
            });
        }
        let peer = hs
            .get_remote_static()
            .ok_or(ChannelError)?
            .try_into()
            .map_err(|_| ChannelError)?;
        if len != 0 || !valid_public_key(&peer) {
            return Err(ChannelError);
        }
        let hash = hs
            .get_handshake_hash()
            .try_into()
            .map_err(|_| ChannelError)?;
        let transport = hs.into_transport_mode()?;
        self.phase = Phase::Encrypted(Box::new(Encrypted {
            transport,
            peer,
            hash,
            auth: Auth::New,
        }));
        Ok(ChannelStep::default())
    }

    pub fn approve(&mut self, pairing_id: &str) -> Result<ChannelStep, ChannelError> {
        if self.expired() {
            return Err(ChannelError);
        }
        let Phase::Encrypted(ch) = &mut self.phase else {
            return Err(ChannelError);
        };
        if !matches!(&ch.auth, Auth::Confirmation { pairing_id: id } if pairing_id == id) {
            return Err(ChannelError);
        }
        let out = ch.encrypt_control(Control::Paired {})?;
        ch.auth = Auth::Ack;
        Ok(ChannelStep {
            outbound: vec![out],
            ..Default::default()
        })
    }

    pub fn finish_pairing(&mut self, identity: &Identity) -> Result<ChannelStep, ChannelError> {
        if self.expired() || self.host_public != identity.public {
            return Err(ChannelError);
        }
        let Phase::Encrypted(ch) = &mut self.phase else {
            return Err(ChannelError);
        };
        let Auth::Saving(id) = ch.auth else {
            return Err(ChannelError);
        };
        if identity.clients.get(&ch.peer) != Some(&id) {
            return Err(ChannelError);
        }
        let ready = ch.encrypt_control(Control::Ready {})?;
        ch.auth = Auth::Ready(id);
        Ok(ChannelStep {
            outbound: vec![ready],
            ready: true,
            ..Default::default()
        })
    }

    pub fn send(&mut self, plain: &[u8], identity: &Identity) -> Result<Vec<u8>, ChannelError> {
        if self.authorized_client(identity).is_none() {
            return Err(ChannelError);
        }
        let Phase::Encrypted(ch) = &mut self.phase else {
            return Err(ChannelError);
        };
        ch.encrypt(plain)
    }
}

impl Encrypted {
    fn encrypt(&mut self, plain: &[u8]) -> Result<Vec<u8>, ChannelError> {
        if plain.len() > MAX_NOISE - 16 {
            return Err(ChannelError);
        }
        let mut cipher = vec![0; plain.len() + 16];
        let len = self.transport.write_message(plain, &mut cipher)?;
        packet(Kind::Transport, &cipher[..len])
    }

    fn encrypt_control(&mut self, control: Control) -> Result<Vec<u8>, ChannelError> {
        self.encrypt(&serde_json::to_vec(&control).map_err(|_| ChannelError)?)
    }

    fn control(
        &mut self,
        control: Control,
        identity: &Identity,
    ) -> Result<ChannelStep, ChannelError> {
        let mut step = ChannelStep::default();
        match (&self.auth, control) {
            (Auth::New, Control::Auth { pinned }) => {
                let id = identity.clients.get(&self.peer).copied();
                step.outbound.push(self.encrypt_control(Control::Auth {
                    pinned: id.is_some(),
                })?);
                if let Some(id) = id.filter(|_| pinned) {
                    step.outbound.push(self.encrypt_control(Control::Ready {})?);
                    step.ready = true;
                    self.auth = Auth::Ready(id);
                } else {
                    self.auth = Auth::Commit;
                }
            }
            (Auth::Commit, Control::PairCommit { digest }) => {
                let client_commit = decode32(&digest)?;
                let nonce = random()?;
                let digest = b64(&commitment(2, &self.hash, &nonce));
                step.outbound
                    .push(self.encrypt_control(Control::PairCommit { digest })?);
                self.auth = Auth::Reveal {
                    client_commit,
                    nonce,
                };
            }
            (
                Auth::Reveal {
                    client_commit,
                    nonce,
                },
                Control::PairReveal {
                    nonce: client_nonce,
                },
            ) => {
                let client_nonce = decode32(&client_nonce)?;
                if commitment(1, &self.hash, &client_nonce) != *client_commit {
                    return Err(ChannelError);
                }
                let sas = digest(b"Keelune/pair-sas/v1", &[&self.hash, &client_nonce, nonce]);
                let digits =
                    u32::from_be_bytes(sas[..4].try_into().map_err(|_| ChannelError)?) % 1_000_000;
                let pairing_id = b64(&random::<16>()?);
                let nonce = b64(nonce);
                step.outbound
                    .push(self.encrypt_control(Control::PairReveal { nonce })?);
                step.prompt = Some(PairingPrompt {
                    pairing_id: pairing_id.clone(),
                    code: format!("{digits:06}"),
                });
                self.auth = Auth::Confirmation { pairing_id };
            }
            (Auth::Ack, Control::PairAck {}) => {
                let (next, id) = identity.enroll(self.peer)?;
                self.auth = Auth::Saving(id);
                step.persist = Some(next);
            }
            _ => return Err(ChannelError),
        }
        Ok(step)
    }
}

#[cfg(test)]
mod tests;
