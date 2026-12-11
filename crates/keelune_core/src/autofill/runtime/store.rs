use super::{
    AutofillIssue, Connection, Core, Effect, IDENTITY_ACCOUNT, Identity, Reply, Runtime, Token,
};
use crate::{KeychainError, KeychainPolicy, Outcome};

pub(super) enum Operation {
    Read(Token),
    Write {
        token: Token,
        next: Identity,
        purpose: Purpose,
        claimed: bool,
    },
}

pub(super) enum Purpose {
    Create,
    Enroll { owner: Token, client: String },
    Revoke,
}

impl Runtime {
    pub(crate) fn retry(&mut self, core: &Core, _now: u64, r: &mut Reply) {
        if !self.active || self.store.is_some() || self.issue != Some(AutofillIssue::SecureStore) {
            return;
        }
        let ids: Vec<_> = self.links.keys().cloned().collect();
        for id in ids {
            self.close(core, &id, r);
        }
        // Reload the committed revision before retrying a failed replacement.
        // Keep denied enrollment IDs until the fresh record confirms removal.
        self.identity = None;
        self.issue = None;
        self.read_identity(core, r);
    }

    pub(super) fn read_identity(&mut self, core: &Core, r: &mut Reply) {
        let token = core.autofill_token();
        self.store = Some(Operation::Read(token));
        r.effects.push(Effect::KeychainGet {
            token,
            account: IDENTITY_ACCOUNT.into(),
            interactive: false,
        });
    }

    pub(super) fn write_identity(
        &mut self,
        core: &Core,
        next: Identity,
        purpose: Purpose,
        r: &mut Reply,
    ) {
        debug_assert!(self.store.is_none());
        let token = core.autofill_token();
        r.effects.push(Effect::KeychainPut {
            token,
            account: IDENTITY_ACCOUNT.into(),
            policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
            bytes: next.encode(),
        });
        self.store = Some(Operation::Write {
            token,
            next,
            purpose,
            claimed: false,
        });
    }

    pub(crate) fn claim_write(&mut self, token: Token, now: u64) -> Option<bool> {
        let Some(Operation::Write {
            token: expected,
            claimed,
            purpose,
            ..
        }) = &mut self.store
        else {
            return None;
        };
        if *expected != token {
            return None;
        }
        if *claimed {
            return Some(false);
        }
        if let Purpose::Enroll { owner, .. } = purpose
            && !self
                .links
                .values()
                .any(|link| link.serial == *owner && !link.expired(now))
        {
            self.store = None;
            return Some(false);
        }
        *claimed = true;
        Some(true)
    }

    pub(crate) fn report_keychain(
        &mut self,
        core: &Core,
        outcome: &Outcome,
        now: u64,
        r: &mut Reply,
    ) -> bool {
        match (&self.store, outcome) {
            (Some(Operation::Read(expected)), Outcome::KeychainRead { token, result })
                if expected == token =>
            {
                self.store = None;
                if self.active {
                    self.identity_read(core, result.as_deref().map(Vec::as_slice), now, r);
                }
            }
            (
                Some(Operation::Write {
                    token: expected,
                    claimed,
                    ..
                }),
                Outcome::KeychainStored { token, result },
            ) if expected == token => {
                if *claimed {
                    self.identity_written(core, result.is_ok(), now, r);
                }
            }
            _ => return false,
        }
        true
    }

    fn identity_read(
        &mut self,
        core: &Core,
        result: Result<&[u8], &KeychainError>,
        now: u64,
        r: &mut Reply,
    ) {
        match result {
            Ok(bytes) => match Identity::decode(bytes) {
                Ok(identity) => {
                    self.identity = Some(identity);
                    self.identity_ready(core, now, r);
                }
                Err(_) => self.store_unavailable(core, r),
            },
            Err(KeychainError::NotFound) => match Identity::generate() {
                Ok(next) => self.write_identity(core, next, Purpose::Create, r),
                Err(_) => self.store_unavailable(core, r),
            },
            Err(_) => self.store_unavailable(core, r),
        }
    }

    fn identity_written(&mut self, core: &Core, success: bool, now: u64, r: &mut Reply) {
        let Some(Operation::Write { next, purpose, .. }) = self.store.take() else {
            unreachable!()
        };
        if !success {
            self.issue = Some(AutofillIssue::SecureStore);
            if let Purpose::Enroll { owner, .. } = purpose
                && let Some(id) = self.link_id(owner)
            {
                self.close(core, &id, r);
            }
            if self.identity.is_none() {
                self.store_unavailable(core, r);
            }
            return;
        }
        self.issue = None;
        self.identity = Some(next);
        if let Purpose::Enroll { owner, client } = purpose {
            let id = self
                .link_id(owner)
                .filter(|id| !self.links[id].expired(now));
            if let Some(id) = id {
                let connection = self.links.get_mut(&id).unwrap().protocol.as_mut().unwrap();
                let step = connection
                    .finish_pairing(self.identity.as_ref().unwrap(), core)
                    .ok();
                if step.is_none() {
                    self.revoked.insert(client);
                }
                self.dispatch(core, &id, step, now, r);
            } else {
                // Retire an enrollment that lost its approving connection after
                // the platform claimed the write but before its receipt arrived.
                self.revoked.insert(client);
            }
        }
        self.identity_ready(core, now, r);
    }

    fn link_id(&self, owner: Token) -> Option<String> {
        self.links
            .iter()
            .find(|(_, link)| link.serial == owner)
            .map(|(id, _)| id.clone())
    }

    fn store_unavailable(&mut self, core: &Core, r: &mut Reply) {
        self.issue = Some(AutofillIssue::SecureStore);
        let ids: Vec<_> = self.links.keys().cloned().collect();
        for id in ids {
            self.close(core, &id, r);
        }
    }

    pub(super) fn persist_revocations(&mut self, core: &Core, r: &mut Reply) {
        if self.store.is_some() {
            return;
        }
        let Some(identity) = &self.identity else {
            return;
        };
        let current = identity.paired_clients();
        self.revoked.retain(|id| current.contains(id));
        if let Some(client) = self.revoked.first() {
            let mut next = identity.clone();
            if next.revoke(client) {
                self.write_identity(core, next, Purpose::Revoke, r);
            } else {
                self.issue = Some(AutofillIssue::SecureStore);
            }
        }
    }

    fn identity_ready(&mut self, core: &Core, now: u64, r: &mut Reply) {
        self.persist_revocations(core, r);
        if !self.active {
            if self.store.is_none() {
                self.identity = None;
            }
            return;
        }
        let ids: Vec<_> = self.links.keys().cloned().collect();
        for id in ids {
            let identity = self.identity.as_ref().unwrap();
            let link = self.links.get_mut(&id).unwrap();
            if link.expired(now)
                || link.client.as_ref().is_some_and(|c| {
                    self.revoked.contains(c)
                        || link
                            .protocol
                            .as_ref()
                            .and_then(|conn| conn.authorized_client(identity))
                            .as_ref()
                            != Some(c)
                })
            {
                self.close(core, &id, r);
                continue;
            }
            if link.protocol.is_none() {
                let Ok(protocol) = Connection::new(identity, core.clock_source()) else {
                    self.close(core, &id, r);
                    continue;
                };
                link.protocol = Some(protocol);
                if let Some(frame) = link.first_frame.take() {
                    // Buffered first frames are handshakes, never authenticated QR jobs.
                    let _ = self.message(core, &id, frame, now, r);
                }
            }
        }
    }
}
