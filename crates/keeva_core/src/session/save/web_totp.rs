//! The web TOTP bind candidate uses the authenticated save transaction.
use keepass::db::EntryId;
use zeroize::{Zeroize, Zeroizing};

use super::{Core, Error, Event, Operation, Reply, State, Token};
use crate::kdbx::writer::{WriteError, history::HistoryLimits};
use crate::session::{Unlocked, totp};
use keepass::{Database, db::Times};

#[derive(Clone)]
pub(in crate::session) struct WebTotpBindOperation {
    pub(in crate::session) bind_id: String,
    pub(in crate::session) snapshot: Token,
    pub(in crate::session) target: WebTotpTarget,
    pub(in crate::session) otp: Zeroizing<String>,
}

#[derive(Clone)]
pub(in crate::session) enum WebTotpTarget {
    Existing {
        entry_id: EntryId,
    },
    NewLogin {
        entry_id: EntryId,
        title: String,
        username: String,
        url: String,
    },
}

pub(crate) struct VerifiedWebTotpSave {
    pub(crate) bind_id: String,
    pub(crate) epoch: u64,
    pub(crate) library: String,
    pub(crate) old_snapshot: Token,
    pub(crate) new_snapshot: Token,
    pub(crate) entry_id: EntryId,
    pub(crate) entry_ref: String,
    pub(crate) group_ref: String,
}

impl WebTotpBindOperation {
    pub(super) fn revoke(&mut self) {
        self.otp.zeroize();
    }

    pub(super) fn entry_id(&self) -> EntryId {
        match self.target {
            WebTotpTarget::Existing { entry_id } | WebTotpTarget::NewLogin { entry_id, .. } => {
                entry_id
            }
        }
    }

    pub(super) fn is_current(&self, vault: &Unlocked) -> bool {
        vault.snapshot == self.snapshot
    }

    pub(super) fn apply(&self, database: &mut Database) -> Result<(), WriteError> {
        match &self.target {
            WebTotpTarget::Existing { entry_id } => {
                let entry = database.entry(*entry_id).ok_or(WriteError::Edit)?;
                let growth = entry
                    .field_edit_allocation_charge(self.otp.len(), 1)
                    .ok_or(WriteError::ResourceLimit)?;
                if database
                    .heap_allocation_charge()
                    .and_then(|bytes| bytes.checked_add(growth))
                    .is_none_or(|bytes| bytes > crate::kdbx::MAX_PARSE_BYTES)
                {
                    return Err(WriteError::ResourceLimit);
                }
                let limits = HistoryLimits::read(database)?;
                let mut entry = database.entry_mut(*entry_id).ok_or(WriteError::Edit)?;
                let history = entry.history.take();
                let previous = (*entry).clone();
                entry.history = history;
                entry.history.get_or_insert_default().append_entry(previous);
                entry.set_protected(totp::FIELD, self.otp.as_str());
                entry.times.last_modification = Some(Times::now());
                limits.trim(database, *entry_id)
            }
            WebTotpTarget::NewLogin {
                entry_id,
                title,
                username,
                url,
            } => {
                let mut root = database.root_mut();
                let mut entry = root
                    .add_entry_with_id(*entry_id)
                    .map_err(|_| WriteError::Edit)?;
                entry.set_unprotected(keepass::db::fields::TITLE, title.as_str());
                entry.set_unprotected(keepass::db::fields::USERNAME, username.as_str());
                entry.set_unprotected(keepass::db::fields::URL, url.as_str());
                entry.set_protected(totp::FIELD, self.otp.as_str());
                Ok(())
            }
        }
    }

    pub(super) fn event(&self, database: &Database, session: &str) -> Option<Event> {
        Some(Event::WebTotpSaved {
            bind_id: self.bind_id.clone(),
            entry: format!("{session}/{}", self.entry_id().uuid()),
            group: database
                .entry(self.entry_id())?
                .parent()
                .id()
                .uuid()
                .to_string(),
        })
    }
}

impl Core {
    /// Retry only the authenticated readback of one unresolved bind. Never issue another write.
    pub fn retry_web_totp_readback(&self, session: &str, bind_id: &str) -> Result<Reply, Error> {
        self.with(|state| {
            super::save_workspace(state, session)?;
            let pending = state.save.pending.as_ref().ok_or(Error::Stale)?;
            if !pending.is_unresolved() {
                return Err(Error::Busy);
            }
            if !matches!(&pending.operation, Operation::WebTotpBind(operation) if operation.bind_id == bind_id) {
                return Err(Error::Stale);
            }
            self.retry_save(state, session, |operation| {
                matches!(operation, Operation::WebTotpBind(operation) if operation.bind_id == bind_id)
            })?.ok_or(Error::Stale)
        })
    }

    pub(in crate::session) fn start_web_totp_save(
        &self,
        state: &mut State,
        session: &str,
        operation: WebTotpBindOperation,
    ) -> Result<Reply, Error> {
        let vault = super::save_workspace(state, session)?;
        if !operation.is_current(vault) {
            return Err(Error::Stale);
        }
        let original = state.non_draft_source(session)?;
        let reply = self.start_save(state, session, Operation::WebTotpBind(operation), original)?;
        state.save.verified_web_totp = None;
        state.save.failed_web_totp = None;
        Ok(reply)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{Effect, FileIdentity, FileRead, Outcome};
    use keepass::{
        Database, DatabaseKey,
        config::KdfConfig,
        db::{Times, fields},
    };

    const OTP: &str = "otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP&issuer=Synthetic";

    fn read(core: &Core, reply: Reply, bytes: &[u8], identity: &FileIdentity) -> Reply {
        let token = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::ReadFile { token, .. } => Some(token),
                _ => None,
            })
            .expect("authenticated save must request a file read");
        core.report_save_receipt(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(bytes.to_vec()),
                    identity: Some(identity.clone()),
                    writable: Some(true),
                }),
            },
            None,
        )
    }

    fn begin_existing_bind() -> (Core, Vec<u8>, Reply, Token, FileIdentity) {
        let bytes = crate::session::tests::fixture();
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let (session, snapshot, entry_id) = core.with(|state| {
            let live = state.unlocked.as_ref().unwrap();
            (
                live.workspace.clone(),
                live.snapshot,
                live.database.root().entries().next().unwrap().id(),
            )
        });
        let reply = core
            .with(|state| {
                core.start_web_totp_save(
                    state,
                    &session,
                    WebTotpBindOperation {
                        bind_id: "synthetic-failure-bind".into(),
                        snapshot,
                        target: WebTotpTarget::Existing { entry_id },
                        otp: Zeroizing::new(OTP.into()),
                    },
                )
            })
            .unwrap();
        (
            core,
            bytes,
            reply,
            snapshot,
            FileIdentity {
                scope: "test".into(),
                value: "fixture".into(),
            },
        )
    }

    #[test]
    fn changed_snapshot_cannot_leave_verified_bind_pending() {
        let (core, bytes, reply, _, identity) = begin_existing_bind();
        let reply = read(&core, reply, &bytes, &identity);
        let (token, candidate) = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(token));
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token,
                result: Ok(Some(identity.clone())),
            },
            None,
        );
        let changed_snapshot = core.with(|state| {
            let token = state.token();
            state.unlocked.as_mut().unwrap().snapshot = token;
            token
        });
        let reply = read(&core, reply, &candidate, &identity);
        assert!(!reply.events.iter().any(|event| matches!(
            event,
            crate::session::Event::Save(super::super::Event::WebTotpSaved { .. })
        )));
        core.with(|state| {
            assert!(state.save.verified_web_totp.is_none());
            assert!(state.save.pending.is_none());
            assert_eq!(state.unlocked.as_ref().unwrap().snapshot, changed_snapshot);
            assert_eq!(
                state
                    .save
                    .failed_web_totp
                    .as_ref()
                    .map(|(id, reason)| (id.as_str(), reason.clone())),
                Some((
                    "synthetic-failure-bind",
                    crate::WebTotpBindError::SaveFailed
                ))
            );
        });
    }

    #[test]
    fn lock_scrubs_pending_bind_otp() {
        let (core, bytes, reply, _, identity) = begin_existing_bind();
        let reply = read(&core, reply, &bytes, &identity);
        let token = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::AtomicReplace { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(token));
        core.lock();
        core.with(|state| {
            let pending = state
                .save
                .pending
                .as_ref()
                .expect("claimed write must retain receipt tracking");
            let Operation::WebTotpBind(operation) = &pending.operation else {
                panic!("claimed write must retain the bind operation identity");
            };
            assert!(
                operation.otp.is_empty(),
                "lock must scrub the pending bind OTP"
            );
            assert!(state.save.verified_web_totp.is_none());
        });
    }

    #[test]
    fn uncertain_candidate_never_records_verified_bind() {
        let (core, bytes, reply, snapshot, identity) = begin_existing_bind();
        let reply = read(&core, reply, &bytes, &identity);
        let (token, candidate) = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(token));
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token,
                result: Err(crate::session::FileError::OutcomeUncertain),
            },
            None,
        );
        let reply = read(&core, reply, &candidate, &identity);
        assert!(!reply.events.iter().any(|event| matches!(
            event,
            crate::session::Event::Save(super::super::Event::WebTotpSaved { .. })
        )));
        core.with(|state| {
            assert!(state.save.verified_web_totp.is_none());
            assert_eq!(state.unlocked.as_ref().unwrap().snapshot, snapshot);
            assert_eq!(
                state
                    .save
                    .failed_web_totp
                    .as_ref()
                    .map(|(id, reason)| (id.as_str(), reason.clone())),
                Some((
                    "synthetic-failure-bind",
                    crate::WebTotpBindError::ReadbackUncertain
                ))
            );
        });
    }

    #[test]
    fn new_login_bind_creates_only_requested_fields_in_root() {
        let bytes = crate::session::tests::fixture();
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let (session, snapshot, root) = core.with(|state| {
            let live = state.unlocked.as_ref().unwrap();
            (
                live.workspace.clone(),
                live.snapshot,
                live.database.root().id(),
            )
        });
        let id = EntryId::new();
        let reply = core
            .with(|state| {
                core.start_web_totp_save(
                    state,
                    &session,
                    WebTotpBindOperation {
                        bind_id: "synthetic-new-bind".into(),
                        snapshot,
                        target: WebTotpTarget::NewLogin {
                            entry_id: id,
                            title: "Synthetic new account".into(),
                            username: "Synthetic new user".into(),
                            url: "https://example.test/login".into(),
                        },
                        otp: Zeroizing::new(OTP.into()),
                    },
                )
            })
            .unwrap();
        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let reply = read(&core, reply, &bytes, &identity);
        let (token, candidate) = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .expect("new bind must prepare a certified candidate");
        let decoded = Database::open(
            &mut candidate.as_slice(),
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
        let entry = decoded
            .entry(id)
            .expect("new bind must create the pinned entry");
        assert_eq!(entry.parent().id(), root);
        assert_eq!(entry.fields.len(), 4);
        for (name, expected) in [
            (fields::TITLE, "Synthetic new account"),
            (fields::USERNAME, "Synthetic new user"),
            (fields::URL, "https://example.test/login"),
        ] {
            assert!(
                entry
                    .fields
                    .get(name)
                    .is_some_and(|v| !v.is_protected() && v.get() == expected)
            );
        }
        assert!(
            entry
                .fields
                .get(totp::FIELD)
                .is_some_and(|v| v.is_protected() && v.get() == OTP)
        );
        assert!(
            entry
                .history
                .as_ref()
                .is_none_or(|history| history.get_entries().is_empty())
        );
        assert!(core.claim_effect(token));
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token,
                result: Ok(Some(identity.clone())),
            },
            None,
        );
        let reply = read(&core, reply, &candidate, &identity);
        assert!(reply.events.iter().any(|event| matches!(event, crate::session::Event::Save(super::super::Event::WebTotpSaved { bind_id, .. }) if bind_id == "synthetic-new-bind")));
        core.with(|state| {
            let receipt = state.save.verified_web_totp.as_ref().unwrap();
            assert_eq!(receipt.entry_id, id);
            assert_eq!(receipt.library, state.access.target.as_ref().unwrap().id);
            assert_eq!(receipt.entry_ref, format!("{session}/{}", id.uuid()));
            assert_eq!(receipt.group_ref, root.uuid().to_string());
        });
    }

    #[test]
    fn existing_bind_preserves_fields_and_authenticates_readback_before_receipt() {
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Synthetic account");
            entry.set_unprotected(fields::USERNAME, "Synthetic user");
            entry.set_unprotected(fields::URL, "https://example.test/account");
            entry.set_protected(fields::PASSWORD, "Synthetic password");
            entry.set_unprotected("Synthetic custom", "Preserved custom");
            entry.tags = vec!["synthetic-tag".into()];
            entry.times.last_modification = Some(Times::epoch());
            entry.id()
        };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let (session, old_snapshot) = core.with(|state| {
            let live = state.unlocked.as_ref().unwrap();
            (live.workspace.clone(), live.snapshot)
        });
        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let operation = WebTotpBindOperation {
            bind_id: "synthetic-bind".into(),
            snapshot: old_snapshot,
            target: WebTotpTarget::Existing { entry_id: id },
            otp: Zeroizing::new(OTP.into()),
        };
        let reply = core
            .with(|state| core.start_web_totp_save(state, &session, operation))
            .expect("web bind must start authenticated save");
        let candidate = read(&core, reply, &bytes, &identity);
        let (token, candidate) = candidate
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .expect("authenticated candidate must request atomic replacement");
        core.with(|state| {
            assert!(
                state.save.verified_web_totp.is_none(),
                "candidate is not verified publication"
            );
            assert_eq!(state.unlocked.as_ref().unwrap().snapshot, old_snapshot);
        });
        let decoded = Database::open(
            &mut candidate.as_slice(),
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
        let entry = decoded.entry(id).unwrap();
        assert!(
            entry
                .fields
                .get(crate::session::totp::FIELD)
                .is_some_and(|v| v.is_protected() && v.get() == OTP)
        );
        assert!(
            entry
                .fields
                .get(fields::PASSWORD)
                .is_some_and(|v| v.is_protected() && v.get() == "Synthetic password")
        );
        assert!(
            entry
                .fields
                .get("Synthetic custom")
                .is_some_and(|v| !v.is_protected() && v.get() == "Preserved custom")
        );
        assert_eq!(entry.parent().id(), db.root().id());
        assert!(entry.tags.iter().map(String::as_str).eq(["synthetic-tag"]));
        assert_ne!(entry.times.last_modification, Some(Times::epoch()));
        let history = entry
            .history
            .as_ref()
            .expect("bind must append the old entry");
        assert_eq!(history.get_entries().len(), 1);
        assert!(
            !history.get_entries()[0]
                .fields
                .contains_key(crate::session::totp::FIELD)
        );
        assert!(core.claim_effect(token));
        let published = FileIdentity {
            scope: "test".into(),
            value: "published".into(),
        };
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token,
                result: Ok(Some(published.clone())),
            },
            None,
        );
        let reply = read(&core, reply, &candidate, &published);
        core.with(|state| {
            let receipt = state
                .save
                .verified_web_totp
                .as_ref()
                .expect("verified publication must record bind receipt");
            assert_eq!(receipt.bind_id, "synthetic-bind");
            assert_eq!(receipt.epoch, state.epoch);
            assert_eq!(receipt.old_snapshot, old_snapshot);
            assert_eq!(
                receipt.new_snapshot,
                state.unlocked.as_ref().unwrap().snapshot
            );
            assert_ne!(receipt.new_snapshot, old_snapshot);
            assert_eq!(receipt.entry_id, id);
            assert!(state.save.failed_web_totp.is_none());
        });
        assert!(reply.events.iter().any(|event| matches!(event, crate::session::Event::Save(super::super::Event::WebTotpSaved { bind_id, .. }) if bind_id == "synthetic-bind")));
    }
}
