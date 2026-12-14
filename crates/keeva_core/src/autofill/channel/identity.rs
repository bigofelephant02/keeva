use super::{ChannelError, b64, random, valid_public_key};
use curve25519_dalek::montgomery::MontgomeryPoint;
use std::collections::{BTreeMap, BTreeSet};
use zeroize::Zeroizing;

// Keychain payload. Magic/version, revision (big endian), local private key,
// then zero or more (remote public key, enrollment id) pairs in key order.
const MAGIC: &[u8; 4] = b"KAF\x01";
const HEADER: usize = 4 + 8 + 32;
const ROW: usize = 32 + 16;
const MAX_CLIENTS: usize = 64;

#[derive(Clone)]
pub struct Identity {
    pub(super) private: Zeroizing<[u8; 32]>,
    pub(super) public: [u8; 32],
    pub(super) revision: u64,
    pub(super) clients: BTreeMap<[u8; 32], [u8; 16]>,
}

impl Identity {
    pub fn generate() -> Result<Self, ChannelError> {
        Ok(Self::new(Zeroizing::new(random()?), 0, BTreeMap::new()))
    }

    fn new(
        private: Zeroizing<[u8; 32]>,
        revision: u64,
        clients: BTreeMap<[u8; 32], [u8; 16]>,
    ) -> Self {
        let public = MontgomeryPoint::mul_base_clamped(*private).to_bytes();
        Self {
            private,
            public,
            revision,
            clients,
        }
    }

    /// Check under exclusive access to the identity. Retain exclusive writer
    /// ownership through the secure-store receipt, then publish the new snapshot.
    pub fn is_successor_of(&self, current: &Identity) -> bool {
        self.public == current.public && current.revision.checked_add(1) == Some(self.revision)
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, ChannelError> {
        if bytes.len() < HEADER
            || bytes.len() > HEADER + MAX_CLIENTS * ROW
            || !bytes.starts_with(MAGIC)
        {
            return Err(ChannelError);
        }
        let (rows, extra) = bytes[HEADER..].as_chunks::<ROW>();
        if !extra.is_empty() {
            return Err(ChannelError);
        }
        let revision = u64::from_be_bytes(bytes[4..12].try_into().map_err(|_| ChannelError)?);
        let private = Zeroizing::new(bytes[12..HEADER].try_into().map_err(|_| ChannelError)?);
        if *private == [0; 32] || revision < rows.len() as u64 {
            return Err(ChannelError);
        }
        let mut clients = BTreeMap::new();
        let mut ids = BTreeSet::new();
        for row in rows {
            let key = row[..32].try_into().map_err(|_| ChannelError)?;
            let id = row[32..].try_into().map_err(|_| ChannelError)?;
            if !valid_public_key(&key) || !ids.insert(id) || clients.insert(key, id).is_some() {
                return Err(ChannelError);
            }
        }
        Ok(Self::new(private, revision, clients))
    }

    pub fn encode(&self) -> Zeroizing<Vec<u8>> {
        let mut bytes = Zeroizing::new(Vec::with_capacity(HEADER + ROW * self.clients.len()));
        bytes.extend_from_slice(MAGIC);
        bytes.extend_from_slice(&self.revision.to_be_bytes());
        bytes.extend_from_slice(self.private.as_slice());
        for (key, id) in &self.clients {
            bytes.extend_from_slice(key);
            bytes.extend_from_slice(id);
        }
        bytes
    }

    pub fn paired_clients(&self) -> Vec<String> {
        self.clients.values().map(|id| b64(id)).collect()
    }

    pub fn revoke(&mut self, client_id: &str) -> bool {
        let Some(key) = self
            .clients
            .iter()
            .find_map(|(key, id)| (b64(id) == client_id).then_some(*key))
        else {
            return false;
        };
        let Some(revision) = self.revision.checked_add(1) else {
            return false;
        };
        self.clients.remove(&key);
        self.revision = revision;
        true
    }

    pub(super) fn enroll(&self, peer: [u8; 32]) -> Result<(Self, [u8; 16]), ChannelError> {
        if self.clients.len() >= MAX_CLIENTS && !self.clients.contains_key(&peer) {
            return Err(ChannelError);
        }
        let mut next = self.clone();
        next.revision = self.revision.checked_add(1).ok_or(ChannelError)?;
        let id = random()?;
        if self.clients.values().any(|v| *v == id) {
            return Err(ChannelError);
        }
        next.clients.insert(peer, id);
        Ok((next, id))
    }
}
